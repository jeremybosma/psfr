import AppKit
import CoreVideo
import FGCore
import FGRemote
import Foundation

extension AppModel {
    private nonisolated func onMain<T>(_ body: @MainActor () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated(body) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
    }

    private nonisolated func encode<T: Encodable>(_ v: T) -> Any {
        (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(v))) ?? [:]
    }

    /// Handles one control request. Runs on the control connection's thread.
    nonisolated func handle(_ req: [String: Any], client: Int) -> [String: Any] {
        func fail(_ m: String) -> [String: Any] { ["ok": false, "error": m] }
        func int(_ k: String, _ d: Int) -> Int { (req[k] as? NSNumber)?.intValue ?? d }
        func double(_ k: String) -> Double? { (req[k] as? NSNumber)?.doubleValue }
        func runSteps(_ steps: [SyntheticStep]) -> [String: Any] {
            do { return ["ok": true, "duration_ms": try mixer.run(steps, owner: client)] }
            catch { return fail("\(error)") }
        }
        guard let cmd = req["cmd"] as? String else { return fail("missing cmd") }
        switch cmd {
        case "status":
            let (phase, detail, console, enhancement, rtt, hw, profile, route, internetReady) = onMain { () -> (String, String, String, Bool, Double, Bool, Any, String, Bool) in
                var detail = ""
                if case .failed(let m) = self.phase { detail = m }
                if case .connecting(let m) = self.phase { detail = m }
                let name: String
                switch self.phase {
                case .needsSetup: name = "needs_setup"
                case .ready: name = "ready"
                case .connecting: name = "connecting"
                case .streaming: name = "streaming"
                case .failed: name = "failed"
                }
                return (name, detail, self.credentials.console?.nickname ?? "", self.enhancement, self.rttMs, self.hardwareDecode, self.encode(self.profile), self.route.rawValue, self.credentials.psn != nil)
            }
            return ["ok": true, "phase": phase, "detail": detail, "console": console, "enhancement": enhancement, "round_trip_ms": rtt,
                    "hardware_decode": hw, "stream_profile": profile, "route": route, "internet_sign_in": internetReady,
                    "thermal_state": ["nominal", "fair", "serious", "critical"][min(3, ProcessInfo.processInfo.thermalState.rawValue)], "on_battery": AppModel.onBattery,
                    "generation_speed_automatic": onMain { self.generationSpeedAutomatic }, "input": encode(mixer.status), "audio": encode(audio.snapshot),
                    "rumble": encode(rumble.status), "system_buttons": onMain { self.gamepad?.systemButtons ?? [:] },
                    "triggers": onMain { self.gamepad?.triggerStatus ?? [:] }]
        case "stats":
            return ["ok": true, "stats": encode(pipeline.stats.snapshot()), "audio": encode(audio.snapshot)]
        case "trace":
            return ["ok": true, "frames": Array(pipeline.trace.suffix(int("count", 240)))]
        case "reset_stats":
            pipeline.stats.reset()
            return ["ok": true]
        case "enhance":
            guard let on = req["on"] as? Bool else { return fail("enhance needs on: true|false") }
            onMain { self.setEnhancement(on) }
            return ["ok": true, "enhancement": on]
        case "set":
            if let s = double("inference_scale") { onMain { self.setInferenceScale(s) } }
            if let f = double("output_fps"), f == 60 || f == 120 { onMain { self.setOutputFPS(f) } }
            if let m = req["muted"] as? Bool { onMain { self.muted = m } }
            if let p = (req["pacing"] as? String).flatMap(Pacing.init(rawValue:)) { onMain { self.setPacing(p) } }
            if let g = req["generation"] as? Bool { pipeline.setGeneration(g) }
            if let v = req["generation_speed"] as? String {
                if let s = GenerationSpeed(rawValue: v) { onMain { self.setGenerationSpeed(s) } } else if v == "automatic" { onMain { self.setGenerationSpeedAutomatic() } }
            }
            if let s = req["scaling"] as? String { onMain { self.setSharpScaling(s == "sharp") } }
            if let a = double("present_ahead") { PresentTuning.ahead = a }
            if let h = double("present_handover") { PresentTuning.handover = h }
            if let c = double("present_choose_after") { PresentTuning.chooseAfter = c }
            return ["ok": true]
        case "profile":
            // Stream settings for the next connection: height 1080|720|540, fps 60|30, codec h264|hevc, bitrate in kbit/s.
            onMain {
                if let h = (req["height"] as? NSNumber)?.intValue, [1080, 720, 540].contains(h) { self.profile.height = h; self.profile.width = h * 16 / 9 }
                if let f = (req["fps"] as? NSNumber)?.intValue, [30, 60].contains(f) { self.profile.fps = f }
                if let c = (req["codec"] as? String).flatMap(VideoCodec.init(rawValue:)) { self.profile.codec = c }
                if let b = (req["bitrate"] as? NSNumber)?.intValue, b >= 2000, b <= 50000 { self.profile.bitrateKbps = b }
                self.saveProfile()
            }
            return ["ok": true, "stream_profile": onMain { self.encode(self.profile) }]
        case "fullscreen":
            let want = req["on"] as? Bool
            onMain {
                guard let w = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil && !($0 is NSPanel) }) else { return }
                if want == nil || want != w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) }
            }
            return ["ok": true]
        case "connect":
            onMain { self.connect() }
            return ["ok": true]
        case "disconnect":
            onMain { self.disconnect() }
            return ["ok": true]
        case "press":
            guard let buttons = req["buttons"] as? [String], !buttons.isEmpty else { return fail("press needs buttons: [names]") }
            return runSteps([SyntheticStep(durationMs: int("ms", 100), buttons: buttons)])
        case "stick":
            guard let side = req["side"] as? String else { return fail("stick needs side: left|right") }
            return runSteps([SyntheticStep(durationMs: int("ms", 200), stick: side, x: double("x") ?? 0, y: double("y") ?? 0)])
        case "trigger":
            guard let side = req["side"] as? String else { return fail("trigger needs side: l2|r2") }
            return runSteps([SyntheticStep(durationMs: int("ms", 200), trigger: side, value: double("value") ?? 1)])
        case "sequence":
            guard let raw = req["steps"], let data = try? JSONSerialization.data(withJSONObject: raw), let steps = try? JSONDecoder().decode([SyntheticStep].self, from: data), !steps.isEmpty
            else { return fail("sequence needs steps: [{at_ms, ms, buttons | stick,x,y | trigger,value}]") }
            return runSteps(steps)
        case "latency":
            // One stick deflection timed against the picture. The scene must be still and must react to the stick at once.
            let side = req["side"] as? String ?? "left"
            if req["motion"] as? Bool == true {
                // Gameplay: the picture is never still, so the input's effect is a jump in how much consecutive pictures differ.
                guard pipeline.probe.armMotion() else { return fail("the picture is moving too much to see the input's effect") }
            } else {
                guard pipeline.probe.stillFor > 0.5 else { return fail("the picture is moving; latency needs a still picture that the stick moves") }
                pipeline.probe.arm()
            }
            do { _ = try mixer.run([SyntheticStep(durationMs: int("ms", 300), stick: side, x: double("x") ?? 0.8, y: double("y") ?? 0)], owner: client) }
            catch { return fail("\(error)") }
            let r = pipeline.probe.wait(timeout: 1.5)
            guard let decoded = r.decodedMs else { return fail("the picture did not change within 1.5 s") }
            var out: [String: Any] = ["ok": true, "input_to_decoded_ms": decoded, "still_before_ms": r.stillBeforeMs, "motion_baseline": pipeline.probe.motionBaseline]
            if let d = r.displayedMs { out["input_to_display_ms"] = d }
            return out
        case "pixels":
            // A region of the newest decoded frame as a small RGB grid, base64: {x, y, w, h} in stream pixels, {out_w, out_h} samples.
            guard let pb = pipeline.latestSource else { return fail("no frame yet") }
            let rect = CGRect(x: int("x", 0), y: int("y", 0), width: int("w", CVPixelBufferGetWidth(pb)), height: int("h", CVPixelBufferGetHeight(pb)))
            let ow = min(256, max(1, int("out_w", 64))), oh = min(256, max(1, int("out_h", 36)))
            guard let data = ImageExport.rgbGrid(pb, rect: rect, width: ow, height: oh) else { return fail("could not read the frame") }
            return ["ok": true, "width": ow, "height": oh, "rgb": data.base64EncodedString()]
        case "key_log":
            return ["ok": true, "events": onMain { self.keyboard?.log ?? [] }, "input": encode(mixer.status)]
        case "release_all":
            mixer.releaseAll()
            return ["ok": true]
        case "estop":
            mixer.emergencyStop()
            return ["ok": true, "emergency_stop": true]
        case "resume":
            mixer.resume()
            return ["ok": true, "emergency_stop": false]
        case "capture":
            let which = req["which"] as? String ?? "source"
            if which == "generated" {
                // Previous real frame, generated frame, next real frame, side by side.
                let set = pipeline.latestGenerated
                guard set.count == 3, let image = ImageExport.sideBySide(set) else { return fail("no generated frame yet") }
                let path = (req["path"] as? String).map { NSString(string: $0).expandingTildeInPath } ?? ControlPath.directory.appendingPathComponent("captures/generated-\(Int(Date().timeIntervalSince1970 * 1000)).png").path
                guard ImageExport.writePNG(image, to: URL(fileURLWithPath: path)) else { return fail("could not write \(path)") }
                return ["ok": true, "path": path, "which": which, "layout": "previous | generated | next"]
            }
            guard let pb = which == "presented" ? pipeline.latestPresented : pipeline.latestSource else { return fail("no frame yet") }
            let stamp = Int(Date().timeIntervalSince1970 * 1000)
            let path = (req["path"] as? String).map { NSString(string: $0).expandingTildeInPath } ?? ControlPath.directory.appendingPathComponent("captures/\(which)-\(stamp).png").path
            guard ImageExport.writePNG(pb, to: URL(fileURLWithPath: path)) else { return fail("could not write \(path)") }
            return ["ok": true, "path": path, "width": CVPixelBufferGetWidth(pb), "height": CVPixelBufferGetHeight(pb), "which": which]
        case "discover":
            let hosts = ConsoleNetwork.discover(host: req["host"] as? String, timeoutMs: int("timeout_ms", 2000))
            return ["ok": true, "consoles": hosts.map { ["address": $0.address, "name": $0.name, "ps5": $0.isPS5, "state": $0.state, "running_app": $0.runningApp] }]
        default:
            return fail("unknown cmd \(cmd)")
        }
    }
}
