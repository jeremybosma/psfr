import FGCore
import Foundation

// Command-line client for the player's control socket.

let usage = """
fgctl: control the running PS5 Frame Gen player

  fgctl status                               connection, controller, audio state
  fgctl stats                                performance measurements
  fgctl reset-stats
  fgctl trace [N]                            the last N received frames: arrival time, verdict, encoded size
  fgctl connect | disconnect
  fgctl discover [ADDRESS]                   look for consoles on the network
  fgctl enhance on|off                       frame generation
  fgctl press BUTTON[,BUTTON...] [MS]        press and release (default 100 ms, max 10000)
  fgctl stick left|right X Y [MS]            deflect a stick, -1...1, y positive is down (default 200 ms)
  fgctl trigger l2|r2 [VALUE] [MS]           pull a trigger, 0...1
  fgctl sequence FILE|-                      timed steps as JSON: [{"at_ms":0,"ms":300,"stick":"right","x":0.6,"y":0}, ...]
  fgctl release                              release all synthetic input now
  fgctl estop | resume                       latch synthetic input off / allow it again
  fgctl capture [PATH] [source|presented|generated]
                                             save the current frame as PNG; "generated" saves previous | generated | next
  fgctl fixture NAME [DIR] | fixture-stop    play an offline test pattern
  fgctl set inference-scale S | set muted true|false | set pacing smooth|responsive
  fgctl raw '{"cmd":"status"}'               send one JSON request

Buttons: \(PadButton.allCases.map { $0.rawValue }.joined(separator: " "))
Socket: \(ControlPath.socket)  (override with PS5FG_SOCKET)
"""

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { print(usage); exit(0) }
args.removeFirst()

func die(_ m: String) -> Never { FileHandle.standardError.write((m + "\n").data(using: .utf8)!); exit(2) }
func arg(_ i: Int) -> String? { i < args.count ? args[i] : nil }

var request: [String: Any]
switch command {
case "status", "stats", "connect", "disconnect", "estop", "resume": request = ["cmd": command]
case "discover":
    request = ["cmd": "discover"]
    if let h = arg(0) { request["host"] = h }
case "reset-stats": request = ["cmd": "reset_stats"]
case "trace": request = ["cmd": "trace", "count": Int(arg(0) ?? "240") ?? 240]
case "release": request = ["cmd": "release_all"]
case "fixture-stop": request = ["cmd": "fixture_stop"]
case "enhance":
    guard let v = arg(0), v == "on" || v == "off" else { die("usage: fgctl enhance on|off") }
    request = ["cmd": "enhance", "on": v == "on"]
case "press":
    guard let b = arg(0) else { die("usage: fgctl press BUTTON[,BUTTON...] [MS]") }
    request = ["cmd": "press", "buttons": b.split(separator: ",").map(String.init), "ms": Int(arg(1) ?? "100") ?? 100]
case "stick":
    guard let side = arg(0), let x = arg(1).flatMap(Double.init), let y = arg(2).flatMap(Double.init) else { die("usage: fgctl stick left|right X Y [MS]") }
    request = ["cmd": "stick", "side": side, "x": x, "y": y, "ms": Int(arg(3) ?? "200") ?? 200]
case "trigger":
    guard let side = arg(0) else { die("usage: fgctl trigger l2|r2 [VALUE] [MS]") }
    request = ["cmd": "trigger", "side": side, "value": Double(arg(1) ?? "1") ?? 1, "ms": Int(arg(2) ?? "200") ?? 200]
case "sequence":
    guard let file = arg(0) else { die("usage: fgctl sequence FILE|-") }
    let data = file == "-" ? FileHandle.standardInput.readDataToEndOfFile() : (FileManager.default.contents(atPath: file) ?? Data())
    guard let steps = try? JSONSerialization.jsonObject(with: data) else { die("could not read a JSON array of steps from \(file)") }
    request = ["cmd": "sequence", "steps": steps]
case "capture":
    request = ["cmd": "capture", "which": arg(1) ?? "source"]
    if let p = arg(0) { request["path"] = URL(fileURLWithPath: NSString(string: p).expandingTildeInPath).path }
case "fixture":
    guard let name = arg(0) else { die("usage: fgctl fixture NAME [DIR]") }
    request = ["cmd": "fixture", "name": name, "dir": URL(fileURLWithPath: arg(1) ?? "fixtures").path]
case "fullscreen":
    request = ["cmd": "fullscreen"]
    if let v = arg(0) { request["on"] = v == "on" }
case "set":
    guard let key = arg(0), let value = arg(1) else { die("usage: fgctl set inference-scale S | set muted true|false") }
    request = ["cmd": "set"]
    if key == "inference-scale" { request["inference_scale"] = Double(value) ?? 1 }
    if key == "muted" { request["muted"] = value == "true" }
    if key == "pacing" { request["pacing"] = value }
    if key == "scaling" { request["scaling"] = value }
    if key == "output-fps" { request["output_fps"] = Double(value) ?? 60 }
    if key == "generation-speed" { request["generation_speed"] = value }
    if key == "present-ahead" { request["present_ahead"] = Double(value) ?? 2 }
    if key == "present-handover" { request["present_handover"] = Double(value) ?? 1.3 }
    if key == "present-choose-after" { request["present_choose_after"] = Double(value) ?? 0 }
    if key == "generation" { request["generation"] = value == "on" || value == "true" }
case "raw":
    guard let json = arg(0), let obj = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { die("usage: fgctl raw '{\"cmd\":...}'") }
    request = obj
case "help", "-h", "--help": print(usage); exit(0)
default: die("unknown command \(command)\n\n" + usage)
}

do {
    let client = try ControlClient()
    let reply = try client.send(request)
    // A sequence holds its inputs only while this connection is open, so wait for it to finish.
    if let ms = reply["duration_ms"] as? Int, reply["ok"] as? Bool == true { Thread.sleep(forTimeInterval: Double(ms) / 1000 + 0.05) }
    let out = try JSONSerialization.data(withJSONObject: reply, options: [.prettyPrinted, .sortedKeys])
    print(String(data: out, encoding: .utf8)!)
    exit(reply["ok"] as? Bool == true ? 0 : 1)
} catch {
    die(error.localizedDescription)
}
