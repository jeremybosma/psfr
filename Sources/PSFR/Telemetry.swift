import FGCore
import Foundation

/// Anonymous performance statistics, one report per streaming session, so the project can see how PSFR runs on other Macs and networks.
/// On by default and switched off in Settings. A report carries no account, console, address, installation identifier, picture, sound or input.
/// Only a packaged release carries the address to send to, so a development build never sends.
@MainActor
final class Telemetry: ObservableObject {
    static let enabledKey = "telemetryEnabled", lastReportKey = "telemetryLastReport"
    let endpoint: URL?
    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: Self.enabledKey) } }
    @Published var lastReport = UserDefaults.standard.string(forKey: Telemetry.lastReportKey) ?? ""

    private var started: Date?
    private var base = StatsSnapshot(), baseAudio = AudioStatus()
    private var ticks = 0
    private var series: [String: [Double]] = [:]
    private var uneven = 0, samples = 0, windows = 0, poorWindows = 0
    private var thermalWorst = ProcessInfo.ThermalState.nominal
    private var battery = false
    private var last: (stats: StatsSnapshot, audio: AudioStatus)?

    init() {
        let url = URL(string: ProcessInfo.processInfo.environment["PSFR_TELEMETRY_URL"] ?? Bundle.main.object(forInfoDictionaryKey: "PSFRTelemetryURL") as? String ?? "")
        endpoint = url?.scheme == "https" ? url : nil
        enabled = UserDefaults.standard.object(forKey: Self.enabledKey) == nil ? true : UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    func begin(stats: StatsSnapshot, audio: AudioStatus) {
        started = Date(); base = stats; baseAudio = audio
        ticks = 0; series = [:]; uneven = 0; samples = 0; windows = 0; poorWindows = 0; thermalWorst = .nominal; battery = false; last = nil
    }

    /// Called twice a second while streaming. Every 20 seconds it keeps one set of numbers from the recent window.
    func tick(stats: StatsSnapshot, audio: AudioStatus, rttMs: Double) {
        guard started != nil else { return }
        last = (stats, audio)
        ticks += 1
        let thermal = ProcessInfo.processInfo.thermalState
        if thermal.rawValue > thermalWorst.rawValue { thermalWorst = thermal }
        if AppModel.onBattery { battery = true }
        guard ticks % 40 == 0 else { return }
        func add(_ k: String, _ v: Double) { if v.isFinite, v > 0 { series[k, default: []].append(v) } }
        add("shown", stats.presentedFPS); add("pictures", stats.distinctFPS)
        add("interval99", stats.presentIntervalMs.p99)
        add("delay50", stats.softwareDelayMs.p50); add("delay95", stats.softwareDelayMs.p95)
        add("gen50", stats.interpolationMs.p50); add("gen95", stats.interpolationMs.p95)
        add("decode50", stats.decodeMs.p50); add("rtt", rttMs)
        uneven += stats.presentIntervalOutliers; samples += stats.presentIntervalSamples
        windows += 1; if stats.link.poor { poorWindows += 1 }
        series["stalls", default: []].append(Double(stats.link.stalls))
    }

    /// Builds the report for the session that just ended and sends it if statistics are switched on. Sessions under a minute are not reported.
    func end(reason: String, model: AppModel, wait: Bool = false) {
        guard let started, let last else { self.started = nil; return }
        self.started = nil
        let duration = Int(Date().timeIntervalSince(started))
        guard enabled, let endpoint, duration >= 60, !(series["shown"] ?? []).isEmpty else { return }
        func median(_ k: String) -> Double? { let s = (series[k] ?? []).sorted(); return s.isEmpty ? nil : s[s.count / 2] }
        let shown = (series["shown"] ?? []).sorted()
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var chars = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &chars, &size, nil, 0)
        let s = last.stats, a = last.audio
        let all: [String: Any?] = [
            "app_version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
            "app_build": Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
            "os_version": "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", "mac_model": String(cString: chars),
            "display_hz": Int(s.displayRefreshHz.rounded()),
            "width": s.width, "height": s.height, "stream_fps": model.streamProfile.fps, "codec": model.streamProfile.codec == .hevc ? "hevc" : "h264",
            "bitrate_kbps": model.streamProfile.bitrateKbps, "hardware_decode": model.hardwareDecode,
            "generation": model.enhancement, "pacing": model.pacing.rawValue, "output_fps": Int(model.outputFPS),
            "scaling": model.sharpScaling ? "sharp" : "standard", "generation_speed": model.generationSpeed.rawValue,
            "generation_speed_automatic": model.generationSpeedAutomatic, "inference_scale": model.inferenceScale,
            "route": model.route == .none ? nil : model.route.rawValue, "duration_s": duration, "windows": shown.count, "cadence": s.cadencePattern,
            "shown_fps_median": median("shown"), "shown_fps_low": shown[shown.count / 20], "new_pictures_fps_median": median("pictures"),
            "interval_p99_ms_median": median("interval99"), "interval_uneven": uneven, "interval_samples": samples,
            "delay_p50_ms_median": median("delay50"), "delay_p95_ms_median": median("delay95"), "delay_p95_ms_worst": series["delay95"]?.max(),
            "generation_p50_ms_median": median("gen50"), "generation_p95_ms_median": median("gen95"), "decode_p50_ms_median": median("decode50"),
            "generated_late": s.generatedLate - base.generatedLate, "generated_failed": s.generatedFailed - base.generatedFailed,
            "frames_lost": s.networkFramesLost - base.networkFramesLost,
            "stalls_per_min_median": median("stalls"), "stalls": s.linkStalls - base.linkStalls, "long_stalls": s.linkLongStalls - base.linkLongStalls,
            "link_poor_share": windows > 0 ? Double(poorWindows) / Double(windows) : nil, "dropped_late": s.droppedLate - base.droppedLate,
            "dropped_overflow": s.droppedOverflow - base.droppedOverflow,
            "audio_underruns": a.underruns - baseAudio.underruns, "audio_resyncs": a.hardResyncs - baseAudio.hardResyncs,
            "rtt_ms_median": median("rtt"), "thermal_worst": ["nominal", "fair", "serious", "critical"][min(thermalWorst.rawValue, 3)],
            "on_battery": battery, "ended": reason,
        ]
        var report = all.compactMapValues { v -> Any? in (v as? Double).map { ($0 * 100).rounded() / 100 } ?? v }
        // Counters that restarted during the session would come out negative; leave those out.
        for (k, v) in report { if let n = v as? Int, n < 0 { report[k] = nil } }
        guard let body = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted]) else { return }
        lastReport = String(decoding: body, as: UTF8.self)
        UserDefaults.standard.set(lastReport, forKey: Self.lastReportKey)
        var request = URLRequest(url: endpoint, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let done = DispatchSemaphore(value: 0)
        URLSession(configuration: .ephemeral).dataTask(with: request) { _, _, _ in done.signal() }.resume()
        // When the app is quitting, give the report a moment to leave.
        if wait { _ = done.wait(timeout: .now() + 2) }
    }
}
