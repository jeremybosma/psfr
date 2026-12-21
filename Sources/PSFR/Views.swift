import FGCore
import FGRemote
import SwiftUI
import WebKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("telemetryNoticeSeen") private var telemetryNoticeSeen = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(pipeline: model.pipeline, active: model.isActive)
            if !showsVideo { idleCard }
        }
        .overlay(alignment: .top) {
            if showsVideo, model.stats.link.poor, !model.linkNoticeDismissed {
                LinkNotice(health: model.stats.link, streamKbps: model.streamProfile.bitrateKbps, suggestedKbps: model.suggestedBitrateKbps,
                           nextKbps: model.profile.bitrateKbps, accept: model.useSuggestedBitrate, dismiss: model.dismissLinkNotice)
            }
        }
        .animation(.default, value: model.stats.link.poor)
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
        .sheet(isPresented: Binding(get: { model.telemetry.endpoint != nil && !telemetryNoticeSeen && !model.showSetup }, set: { if !$0 { telemetryNoticeSeen = true } })) {
            StatisticsNotice(telemetry: model.telemetry) { telemetryNoticeSeen = true }
        }
    }

    private var showsVideo: Bool {
        switch model.phase { case .streaming: return true; default: return false }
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
            case .connecting(let m) where model.passcode != nil:
                Text(m).font(.title2.weight(.semibold))
                PasscodeEntry(prompt: model.passcode!, submit: model.submitPasscode, cancel: model.disconnect)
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

/// Asks for the four digits a PlayStation user set as login passcode. They exist only in this field until they are sent.
struct PasscodeEntry: View {
    let prompt: PasscodePrompt
    let submit: (String) -> Void
    let cancel: () -> Void
    @State private var code = ""
    @FocusState private var focused: Bool

    private func send() { submit(code); code = "" }

    var body: some View {
        VStack(spacing: 14) {
            Text(prompt.state == .wrong ? "That passcode was not right. Try again." : "The four digits you enter on the PS5 to log in. PSFR does not save them.")
                .foregroundStyle(prompt.state == .wrong ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            SecureField("Passcode", text: $code)
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.center).frame(width: 140)
                .focused($focused)
                .onChange(of: code) { _, typed in code = PasscodePrompt.digits(in: typed) }
                .onSubmit(send)
                .disabled(prompt.state == .checking)
            HStack {
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("Continue", action: send).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(code.count != PasscodePrompt.length || prompt.state == .checking)
            }
            .controlSize(.large)
            ProgressView().controlSize(.small).opacity(prompt.state == .checking ? 1 : 0)
        }
        .onAppear { focused = true }
        .onChange(of: prompt.state) { _, state in if state != .checking { focused = true } }
    }
}

/// Shown over the picture while the network keeps interrupting the stream, so the stutter is not mistaken for the app or the game.
struct LinkNotice: View {
    let health: LinkHealth
    /// What this session asked the PS5 for, a lower bitrate worth trying if there is one, and what the next session will ask for.
    let streamKbps: Int, suggestedKbps: Int?, nextKbps: Int
    let accept: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "wifi.exclamationmark").font(.title3).foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your network is interrupting the stream").font(.callout.weight(.semibold))
                Text("\(health.stalls) short freezes in the last minute. That causes stutter and extra delay. A network cable to the PS5 helps most, then one to this Mac, then a less crowded Wi-Fi band.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let suggestedKbps {
                    if nextKbps <= suggestedKbps {
                        Text("The next session will use \(nextKbps / 1000) Mbit/s. To switch now, press Stop and then Start.")
                            .font(.caption).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                    } else {
                        Text("This stream asks for up to \(streamKbps / 1000) Mbit/s. A lower bitrate gives the network less to carry and may help.")
                            .font(.caption).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                        Button("Use \(suggestedKbps / 1000) Mbit/s Next Time", action: accept).controlSize(.small).padding(.top, 4)
                    }
                }
            }
            Button(action: dismiss) { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Hide until the next session")
        }
        .padding(12).frame(maxWidth: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(.top, 12)
        .transition(.move(edge: .top).combined(with: .opacity))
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
            Section("Network") {
                row("Link", s.link.poor ? "Interrupting the stream" : "Steady")
                row("Stalls in the last minute", "\(s.link.stalls), \(s.link.longStalls) over 100 ms")
                row("Longest stall", ms(s.link.longestMs))
                row("Stalls this session", "\(s.linkStalls), \(s.linkLongStalls) over 100 ms")
                row("Frames lost / not rebuilt", "\(s.networkFramesLost) / \(s.fecFailures)")
                row("Arrival jitter", "\(ms(s.arrivalJitterMs.p50)) (p95 \(ms(s.arrivalJitterMs.p95)))")
                if let wifi = WiFi.summary { LabeledContent("This Mac's Wi-Fi") { Text(wifi).foregroundStyle(.secondary).multilineTextAlignment(.trailing) } }
                Text("A stall is a frame that arrived more than 25 ms late. More than \(LinkMonitor.poorStalls) a minute, or \(LinkMonitor.poorLongStalls) long ones, shows as stutter and adds delay. PSFR cannot repair it: a network cable to the PS5 helps most, then one to this Mac, then a less crowded Wi-Fi band.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Frame generation") {
                row("Engine", s.interpolator == "VTLowLatencyFrameInterpolation" ? "Apple low-latency interpolation" : s.interpolator)
                row("Inference size", s.inferenceWidth > 0 ? "\(s.inferenceWidth) × \(s.inferenceHeight)" : "–")
                row("Generated", "\(fps(s.generatedFPS)) FPS")
                row("Generation time", "\(ms(s.interpolationMs.p50)) (p95 \(ms(s.interpolationMs.p95)))")
                row("Generated too late / skipped", "\(s.generatedLate) / \(s.generatedFailed)")
                PacingPicker(); OutputPicker(); GenerationSpeedPicker()
                Picker("Inference", selection: Binding(get: { model.inferenceScale }, set: { model.setInferenceScale($0) })) {
                    Text("Full resolution").tag(1.0)
                    Text("2/3 (faster, softer)").tag(0.6667)
                    Text("1/2 (fastest, softest)").tag(0.5)
                }
            }
            Section("Presentation") {
                row("Display", String(format: "%.0f Hz", s.displayRefreshHz))
                ScalingPicker()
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
                StreamProfilePickers()
                SettingsLink { Text("All Settings…") }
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

/// Shown once, the first time a downloaded copy starts: says that statistics are shared and puts the switch right there.
struct StatisticsNotice: View {
    @ObservedObject var telemetry: Telemetry
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Help make PSFR better").font(.title2.weight(.semibold))
            Text("After a session, PSFR sends anonymous performance statistics: how smoothly it ran, on which Mac model, with which settings. Nothing about your PlayStation account, your console, what you play, or any picture, sound or input is sent.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Share anonymous performance statistics", isOn: $telemetry.enabled)
            Text("You can change this at any time in PSFR > Settings > Privacy.").font(.callout).foregroundStyle(.secondary)
            HStack {
                Link("What is sent", destination: URL(string: "https://psfr.jeremybosma.nl/privacy")!)
                Spacer()
                Button("Continue") { done() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 440)
    }
}
