import FGCore
import FGRemote
import SwiftUI
import WebKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(pipeline: model.pipeline)
            if !showsVideo { idleCard }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) { statusPills }
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Frame generation", selection: Binding(get: { model.enhancement }, set: { model.setEnhancement($0) })) {
                    Text("Off").tag(false)
                    Text("60 FPS").tag(true)
                }
                .pickerStyle(.segmented)
                .help("Generate in-between frames so 30 FPS gameplay is shown at 60 FPS. Off shows the stream untouched.")
                Button { model.isActive ? model.disconnect() : model.connect() } label: {
                    Label(model.isActive ? "Stop" : "Start", systemImage: model.isActive ? "stop.fill" : "play.fill")
                }
                .help(model.isActive ? "Stop streaming" : "Start streaming from your PS5")
                Button { NSApp.keyWindow?.toggleFullScreen(nil) } label: { Label("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") }
                    .help("Full screen")
                Button { model.showKeys.toggle() } label: { Label("Keyboard Controls", systemImage: "keyboard") }
                    .help("Play with the keyboard: shows which key is which button")
                    .popover(isPresented: $model.showKeys, arrowEdge: .bottom) { KeyboardHelp() }
                Button { model.showDiagnostics.toggle() } label: { Label("Diagnostics", systemImage: "waveform.path.ecg") }
                    .help("Measurements and advanced settings")
            }
        }
        .inspector(isPresented: $model.showDiagnostics) {
            DiagnosticsView().inspectorColumnWidth(min: 300, ideal: 330, max: 420)
        }
        .sheet(isPresented: $model.showSetup) { SetupView().environmentObject(model) }
    }

    private var showsVideo: Bool {
        switch model.phase { case .streaming, .fixture: return true; default: return false }
    }

    private var statusPills: some View {
        HStack(spacing: 10) {
            Label(model.phase.label, systemImage: "circle.fill")
                .labelStyle(DotLabel(color: phaseColor))
            if model.phase == .streaming {
                Label(model.route == .internet ? "Internet" : "Local network", systemImage: model.route == .internet ? "globe" : "wifi")
                    .help(model.route == .internet ? "Connected through the internet, set up by PlayStation Network" : "Connected directly on this network")
            }
            Label(controllerText, systemImage: "gamecontroller.fill")
                .foregroundStyle(model.input.physicalConnected || model.input.keyboardActive ? .primary : .secondary)
            if showsVideo {
                Text("\(Int(model.stats.presentedFPS.rounded())) FPS")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 6)
    }

    private var controllerText: String {
        if model.input.emergencyStop { return "Keyboard and agent input stopped" }
        if model.input.syntheticActive { return "Agent input" }
        return model.input.physicalConnected ? model.input.physicalName : "Keyboard"
    }

    private var phaseColor: Color {
        switch model.phase {
        case .streaming: return .green
        case .fixture: return .blue
        case .connecting: return .yellow
        case .failed: return .red
        default: return .gray
        }
    }

    @ViewBuilder private var idleCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "playstation.logo").font(.system(size: 44)).foregroundStyle(.secondary)
            switch model.phase {
            case .needsSetup:
                Text("Pair this Mac with your PS5").font(.title2.weight(.semibold))
                Text("You sign in to PlayStation once and enter a pairing code from the console.").foregroundStyle(.secondary)
                Button("Set Up…") { model.showSetup = true }.buttonStyle(.borderedProminent).controlSize(.large)
            case .connecting(let m):
                ProgressView().controlSize(.large)
                Text(m).font(.title3)
                Button("Cancel") { model.disconnect() }
            case .failed(let m):
                Text("Could not keep the connection").font(.title2.weight(.semibold))
                Text(m).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
                HStack {
                    Button("Set Up…") { model.showSetup = true }.controlSize(.large)
                    Button("Try Again") { model.connect() }.buttonStyle(.borderedProminent).controlSize(.large)
                }
            default:
                Text(model.credentials.console?.nickname ?? "PS5").font(.title2.weight(.semibold))
                Text("Frame generation is \(model.enhancement ? "on: 30 FPS gameplay is shown at 60 FPS" : "off").").foregroundStyle(.secondary)
                Button("Start") { model.connect() }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
        }
        .padding(36)
        .foregroundStyle(.white)
    }
}

/// The keyboard's controller bindings, grouped the way a controller is laid out.
struct KeyboardHelp: View {
    private func keys(_ label: String) -> String {
        KeyboardPad.bindings.filter { $0.label == label }.map(\.key).joined(separator: " or ")
    }

    private func group(_ title: String, _ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            ForEach(rows, id: \.0) { row in
                HStack { Text(row.0); Spacer(minLength: 16); Text(row.1).monospaced().foregroundStyle(.secondary) }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 14) {
                    group("Sticks", [("Left stick", "W A S D"), ("Right stick", "↑ ← ↓ →"), ("L3", keys("L3 (press left stick)")), ("R3", keys("R3 (press right stick)"))])
                    group("D-pad", [("Up / Left / Down / Right", "T F G H")])
                    group("Shoulders", [("L1", keys("L1")), ("R1", keys("R1")), ("L2", keys("L2")), ("R2", keys("R2"))])
                }.frame(width: 250)
                VStack(alignment: .leading, spacing: 14) {
                    group("Buttons", ["Cross", "Circle", "Square", "Triangle"].map { ($0, keys($0)) })
                    group("System", [("Options", keys("Options")), ("Create", keys("Create")), ("Touchpad click", keys("Touchpad click")), ("PS button", keys("PS button"))])
                }.frame(width: 220)
            }
            Text("Keys work while this window is in front and a session is running, and let go when you switch away. ⌘. stops keyboard and agent input; press it again to resume.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 540)
    }
}

struct DotLabel: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) { configuration.icon.font(.system(size: 8)).foregroundStyle(color); configuration.title }
    }
}

struct DiagnosticsView: View {
    @EnvironmentObject var model: AppModel

    private func ms(_ v: Double) -> String { String(format: "%.1f ms", v) }
    private func fps(_ v: Double) -> String { String(format: "%.0f", v) }

    var body: some View {
        let s = model.stats
        Form {
            Section("Stream") {
                row("Resolution", "\(s.width) × \(s.height)")
                row("Stream rate", "\(fps(s.streamFPS)) FPS")
                row("New pictures", "\(fps(s.distinctFPS)) FPS (\(s.cadencePattern))")
                row("Frames lost on network", "\(s.networkFramesLost)")
                row("Decode", "\(ms(s.decodeMs.p50))\(model.hardwareDecode ? " hardware" : "")")
                row("Round trip", ms(model.rttMs))
            }
            Section("Frame generation") {
                row("Engine", s.interpolator == "VTLowLatencyFrameInterpolation" ? "Apple low-latency interpolation" : s.interpolator)
                row("Inference size", s.inferenceWidth > 0 ? "\(s.inferenceWidth) × \(s.inferenceHeight)" : "–")
                row("Generated", "\(fps(s.generatedFPS)) FPS")
                row("Generation time", "\(ms(s.interpolationMs.p50)) (p95 \(ms(s.interpolationMs.p95)))")
                row("Generated too late / skipped", "\(s.generatedLate) / \(s.generatedFailed)")
                Picker("Pacing", selection: Binding(get: { model.pacing }, set: { model.setPacing($0) })) {
                    Text("Smooth").tag(Pacing.smooth)
                    Text("Responsive").tag(Pacing.responsive)
                }
                .help("Smooth waits out more network jitter for even motion. Responsive cuts delay and shows more frames late on an uneven network.")
                Picker("Output", selection: Binding(get: { model.outputFPS }, set: { model.setOutputFPS($0) })) {
                    Text("60 FPS").tag(60.0)
                    Text("120 FPS (more delay)").tag(120.0)
                }
                .disabled((NSScreen.main?.maximumFramesPerSecond ?? 60) < 120)
                .help("120 FPS needs a 120 Hz display. A 30 FPS game gets three generated frames per picture instead of one: smoother motion, about 40 ms more delay, and the GPU works almost continuously. A 60 FPS game gets one generated frame per picture and about 15 ms more delay than with generation off.")
                Picker("Generation speed", selection: Binding(get: { model.generationSpeedAutomatic ? "automatic" : model.generationSpeed.rawValue },
                                                              set: { v in if let s = GenerationSpeed(rawValue: v) { model.setGenerationSpeed(s) } else { model.setGenerationSpeedAutomatic() } })) {
                    Text("Automatic (now \(model.generationSpeed == .fast ? "Fast" : "Power saving"))").tag("automatic")
                    Text("Fast").tag(GenerationSpeed.fast.rawValue)
                    Text("Fastest (most power)").tag(GenerationSpeed.fastest.rawValue)
                    Text("Power saving (slower)").tag(GenerationSpeed.normal.rawValue)
                }
                .help("The GPU slows down when it idles between frames. Fast keeps it awake just before each frame is generated: about 9 ms less delay for about 5 W more power. Power saving leaves it alone. Automatic uses Fast on the power adapter and Power saving on battery.")
                Picker("Inference", selection: Binding(get: { model.inferenceScale }, set: { model.setInferenceScale($0) })) {
                    Text("Full resolution").tag(1.0)
                    Text("2/3 (faster, softer)").tag(0.6667)
                    Text("1/2 (fastest, softest)").tag(0.5)
                }
            }
            Section("Presentation") {
                row("Display", String(format: "%.0f Hz", s.displayRefreshHz))
                Picker("Scaling", selection: Binding(get: { model.sharpScaling }, set: { model.setSharpScaling($0) })) {
                    Text("Sharp (Lanczos)").tag(true)
                    Text("Standard (bilinear)").tag(false)
                }
                .help("How the 1080p picture is enlarged to the window. Sharp keeps edges and text crisper for well under a millisecond of GPU time per frame. It adds no detail that is not in the stream.")
                row("Shown on display", "\(fps(s.presentedFPS)) FPS")
                row("Frame interval", "\(ms(s.presentIntervalMs.mean)) (p99 \(ms(s.presentIntervalMs.p99)))")
                row("Uneven intervals", "\(s.presentIntervalOutliers) of \(s.presentIntervalSamples)")
                row("Dropped late / overflow", "\(s.droppedLate) / \(s.droppedOverflow)")
                row("Software delay", "\(ms(s.softwareDelayMs.p50)) (p95 \(ms(s.softwareDelayMs.p95)))")
                row("Queue", "\(s.queueDepth) frames, target \(ms(s.targetDelayMs))")
            }
            Section("Audio") {
                row("Buffer", "\(ms(model.audioStatus.bufferedMs)) of \(ms(model.audioStatus.targetMs))")
                row("Underruns / resyncs", "\(model.audioStatus.underruns) / \(model.audioStatus.hardResyncs)")
                Toggle("Mute", isOn: $model.muted)
            }
            Section("Input") {
                row("Controller", model.input.physicalConnected ? model.input.physicalName : "None")
                row("Agent input", model.input.emergencyStop ? "Stopped" : (model.input.physicalHasControl ? "Paused: controller in use" : (model.input.syntheticActive ? "Active" : "Idle")))
                row("Pressed", model.input.buttons.isEmpty ? "–" : model.input.buttons.joined(separator: " "))
                HStack {
                    Button("Stop Agent Input") { model.mixer.emergencyStop() }
                    if model.input.emergencyStop { Button("Allow Again") { model.mixer.resume() } }
                }
            }
            Section("Next session") {
                Picker("Resolution", selection: $model.profile.height) { Text("1080p").tag(1080); Text("720p").tag(720); Text("540p").tag(540) }
                Picker("Stream rate", selection: $model.profile.fps) { Text("60 FPS").tag(60); Text("30 FPS").tag(30) }
                Picker("Codec", selection: $model.profile.codec) { Text("H.264").tag(VideoCodec.h264); Text("HEVC").tag(VideoCodec.hevc) }
                Picker("Bitrate", selection: $model.profile.bitrateKbps) { Text("10 Mbit/s").tag(10000); Text("15 Mbit/s").tag(15000); Text("25 Mbit/s").tag(25000); Text("35 Mbit/s").tag(35000) }
                Button("Pair With a Console…") { model.showSetup = true }
            }
            .onChange(of: model.profile) { _, p in
                model.profile.width = p.height * 16 / 9
                model.saveProfile()
            }
        }
        .formStyle(.grouped)
        .font(.callout)
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title) { Text(value).monospacedDigit().foregroundStyle(.secondary) }
    }
}

struct SetupView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showLogin = false
    @State private var pasted = ""
    @State private var consoles: [ConsoleHost] = []
    @State private var address = ""
    @State private var pin = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Pair with your PS5").font(.title2.weight(.semibold))
            step(1, "Sign in to PlayStation", done: model.credentials.isSignedIn) {
                Text("This reads your account number for pairing and keeps a sign-in token on this Mac, which PlayStation Network needs to connect you when you are away from home. Your password stays with Sony.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(model.credentials.isSignedIn ? "Change Account…" : "Sign In…") { showLogin = true }
                    Button("Sign In With Safari") { NSWorkspace.shared.open(PSNAccount.loginURL()) }
                }
                HStack {
                    TextField("If you used Safari: paste the address of the final \"redirect\" page", text: $pasted).textFieldStyle(.roundedBorder)
                    Button("Use") { resolve(pasted) }.disabled(pasted.isEmpty)
                }
            }
            step(2, "Find the console", done: !address.isEmpty) {
                HStack {
                    Button("Search Network") { search() }
                    TextField("or type its IP address", text: $address).textFieldStyle(.roundedBorder).frame(width: 200)
                }
                ForEach(consoles) { c in
                    Button { address = c.address } label: {
                        Label("\(c.name) · \(c.address) · \(c.state)", systemImage: address == c.address ? "checkmark.circle.fill" : "circle")
                    }.buttonStyle(.plain)
                }
            }
            step(3, "Enter the pairing code", done: model.credentials.console != nil) {
                Text("On the PS5: Settings → System → Remote Play → Pair Device.").foregroundStyle(.secondary)
                HStack {
                    TextField("8 digits", text: $pin).textFieldStyle(.roundedBorder).frame(width: 140)
                    Button("Pair") { pair() }.buttonStyle(.borderedProminent)
                        .disabled(!model.credentials.isSignedIn || address.isEmpty || pin.filter(\.isNumber).count != 8)
                }
            }
            if busy { ProgressView().controlSize(.small) }
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear { address = model.credentials.console?.address ?? "" }
        .sheet(isPresented: $showLogin) {
            VStack(spacing: 0) {
                LoginWebView { url in showLogin = false; resolve(url) }
                HStack { Spacer(); Button("Cancel") { showLogin = false }.padding(10) }
            }
            .frame(width: 520, height: 720)
        }
    }

    private func step<C: View>(_ n: Int, _ title: String, done: Bool, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("\(n). \(title)", systemImage: done ? "checkmark.circle.fill" : "circle").font(.headline).foregroundStyle(done ? .green : .primary)
            content().padding(.leading, 26)
        }
    }

    private func resolve(_ redirect: String) {
        busy = true; error = nil
        Task {
            do {
                let signedIn = try await PSNAccount.signIn(fromRedirect: redirect)
                model.credentials.accountID = signedIn.accountID
                model.credentials.psn = signedIn.tokens
                model.saveCredentials()
                pasted = ""
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    private func search() {
        busy = true; error = nil
        Task.detached {
            let found = ConsoleNetwork.discover(timeoutMs: 2000)
            await MainActor.run {
                consoles = found
                if let first = found.first, address.isEmpty { address = first.address }
                if found.isEmpty { error = "No console answered. Check that the PS5 is on and that this app may use the local network (System Settings → Privacy & Security → Local Network), or type its IP address." }
                busy = false
            }
        }
    }

    private func pair() {
        guard let account = model.credentials.accountID else { return }
        busy = true; error = nil
        let address = address, pin = pin
        Task.detached {
            let known = ConsoleNetwork.discover(host: address, timeoutMs: 800).first
            let result = Result { try ConsoleNetwork.register(address: address, isPS5: known?.isPS5 ?? true, accountID: account, pin: pin) }
            await MainActor.run {
                switch result {
                case .success(var console):
                    if console.nickname.isEmpty { console.nickname = known?.name ?? "PS5" }
                    model.credentials.console = console
                    model.saveCredentials()
                    self.pin = ""
                case .failure(let e): error = e.localizedDescription
                }
                busy = false
            }
        }
    }
}

/// Sony's sign-in page. The view only watches for the final redirect, which carries a one-time code.
struct LoginWebView: NSViewRepresentable {
    let onRedirect: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onRedirect) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        view.load(URLRequest(url: PSNAccount.loginURL()))
        return view
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onRedirect: (String) -> Void
        init(_ f: @escaping (String) -> Void) { onRedirect = f }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = action.request.url?.absoluteString, url.hasPrefix(PSNAccount.redirectPrefix) {
                decisionHandler(.cancel)
                onRedirect(url)
                return
            }
            decisionHandler(.allow)
        }
    }
}
