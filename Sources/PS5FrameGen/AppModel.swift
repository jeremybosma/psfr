import AppKit
import FGCore
import FGRemote
import Foundation

/// Holds the session where the input timer thread can reach it without touching the main actor.
final class SessionBox {
    private let lock = NSLock()
    private var session: RemoteSession?
    func set(_ s: RemoteSession?) { lock.lock(); session = s; lock.unlock() }
    func get() -> RemoteSession? { lock.lock(); defer { lock.unlock() }; return session }
}

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case needsSetup, ready, connecting(String), streaming, fixture(String), failed(String)
        var label: String {
            switch self {
            case .needsSetup: return "Not paired"
            case .ready: return "Ready"
            case .connecting(let m): return m
            case .streaming: return "Connected"
            case .fixture(let n): return "Test pattern: \(n)"
            case .failed: return "Disconnected"
            }
        }
    }

    @Published var phase: Phase = .ready
    @Published var enhancement = true
    @Published var stats = StatsSnapshot()
    @Published var input = InputStatus()
    @Published var audioStatus = AudioStatus()
    @Published var credentials = CredentialStore.load()
    @Published var profile = StreamProfile()
    @Published var showDiagnostics = false
    @Published var showSetup = false
    @Published var inferenceScale = 1.0
    @Published var pacing = Pacing.smooth
    @Published var rttMs = 0.0
    @Published var hardwareDecode = false
    @Published var muted = false
    @Published var messages: [String] = []

    nonisolated let pipeline = FramePipeline(enhancement: true, outputFPS: 60)
    nonisolated let mixer = InputMixer()
    nonisolated let audio = AudioPlayer()
    nonisolated let box = SessionBox()
    private var gamepad: Gamepad?
    private var server: ControlServer?
    private var fixture: (player: FixturePlayer, decoder: VideoDecoder)?
    private var timer: Timer?

    init() {
        if let d = UserDefaults.standard.data(forKey: "profile"), let p = try? JSONDecoder().decode(StreamProfile.self, from: d) { profile = p }
        if let p = UserDefaults.standard.string(forKey: "pacing").flatMap(Pacing.init(rawValue:)) { pacing = p; pipeline.setPacing(p) }
        phase = credentials.console == nil || credentials.accountID == nil ? .needsSetup : .ready
        gamepad = Gamepad(mixer: mixer)
        mixer.onState = { [box] state in box.get()?.setController(state) }
        let s = ControlServer(handler: { [weak self] req, client in self?.handle(req, client: client) ?? ["ok": false, "error": "shutting down"] },
                              onDisconnect: { [mixer] client in mixer.ownerDisconnected(client) })
        do { try s.start(); server = s } catch { note("Control socket unavailable: \(error.localizedDescription)") }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--fixture"), i + 1 < args.count {
            let dir = args.firstIndex(of: "--fixtures").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "fixtures"
            DispatchQueue.main.async { _ = self.startFixture(directory: dir, name: args[i + 1], loop: true) }
        } else if args.contains("--connect") {
            DispatchQueue.main.async { self.connect() }
        }
    }

    func note(_ m: String) {
        messages.append(m)
        if messages.count > 200 { messages.removeFirst(messages.count - 200) }
    }

    private func refresh() {
        stats = pipeline.stats.snapshot()
        input = mixer.status
        audioStatus = audio.snapshot
        if let s = box.get() { rttMs = s.roundTripMs; hardwareDecode = s.isHardwareDecoding }
        audio.setVideoDelay(seconds: enhancement ? stats.targetDelayMs / 1000 : 0)
        audio.muted = muted
    }

    func setEnhancement(_ on: Bool) {
        enhancement = on
        pipeline.setEnhancement(on)
    }

    func setPacing(_ p: Pacing) {
        pacing = p
        pipeline.setPacing(p)
        UserDefaults.standard.set(p.rawValue, forKey: "pacing")
    }

    func setInferenceScale(_ s: Double) {
        inferenceScale = s
        pipeline.setInferenceScale(s)
    }

    func saveProfile() {
        if let d = try? JSONEncoder().encode(profile) { UserDefaults.standard.set(d, forKey: "profile") }
    }

    func saveCredentials() {
        CredentialStore.save(credentials)
        if case .needsSetup = phase, credentials.console != nil, credentials.accountID != nil { phase = .ready }
    }

    var isActive: Bool {
        switch phase { case .streaming, .connecting, .fixture: return true; default: return false }
    }

    // MARK: Live session

    func connect() {
        guard let console = credentials.console, let account = credentials.accountID else { showSetup = true; return }
        stopFixture()
        guard box.get() == nil else { return }
        phase = .connecting("Looking for \(console.nickname)…")
        let profile = profile
        Task.detached { [weak self] in
            var hosts = ConsoleNetwork.discover(host: console.address, timeoutMs: 1000)
            if hosts.first?.state == "standby" {
                await MainActor.run { self?.phase = .connecting("Waking \(console.nickname)…") }
                ConsoleNetwork.wake(console)
                for _ in 0..<40 where hosts.first?.state != "ready" {
                    hosts = ConsoleNetwork.discover(host: console.address, timeoutMs: 1500)
                }
                // The console needs a moment after it reports ready before it accepts a session.
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
            let found = hosts
            await MainActor.run {
                guard let self, case .connecting = self.phase else { return }
                guard found.first?.state == "ready" else {
                    self.phase = .failed(found.isEmpty ? "\(console.nickname) did not answer at \(console.address). Check that it is on and on this network." : "\(console.nickname) did not wake up.")
                    return
                }
                self.startSession(console: console, account: account, profile: profile)
            }
        }
    }

    private func startSession(console: RegisteredConsole, account: String, profile: StreamProfile) {
        phase = .connecting("Connecting to \(console.nickname)…")
        do {
            let session = try RemoteSession(console: console, accountID: account, profile: profile, pipeline: pipeline, audio: audio)
            session.onEvent = { [weak self] event in Task { @MainActor in self?.handleEvent(event) } }
            session.onLog = { [weak self] line in Task { @MainActor in self?.note(line) } }
            pipeline.discontinuity()
            pipeline.stats.reset()
            box.set(session)
            try session.start()
        } catch {
            teardown()
            phase = .failed(error.localizedDescription)
        }
    }

    private func handleEvent(_ event: SessionEvent) {
        switch event {
        case .connected:
            phase = .streaming
            mixer.setStreamActive(true)
        case .loginPinRequested:
            note("The console asked for its login passcode; that is not supported yet.")
        case .quit(let reason, let isError):
            teardown()
            phase = isError ? .failed(reason) : .ready
            note("Session ended: \(reason)")
        case .nickname:
            break
        }
    }

    /// Returns input to neutral first, then releases the session off the main thread (closing joins libchiaki's threads).
    private func teardown() {
        mixer.setStreamActive(false)
        let s = box.get()
        box.set(nil)
        s?.setController(.neutral)
        audio.stop()
        if let s { DispatchQueue.global().async { s.close() } }
        pipeline.discontinuity()
    }

    func disconnect() {
        stopFixture()
        teardown()
        if credentials.console == nil || credentials.accountID == nil { phase = .needsSetup } else { phase = .ready }
    }

    // MARK: Offline fixtures

    func startFixture(directory: String, name: String, loop: Bool) -> String? {
        teardown()
        stopFixture()
        do {
            let player = try FixturePlayer(directory: URL(fileURLWithPath: directory), name: name)
            let decoder = VideoDecoder(codec: player.manifest.codec)
            let pipeline = pipeline
            decoder.onFrame = { pb, ctx, ms in pipeline.stats.sample("decode", ms: ms); pipeline.ingest(pb, context: ctx) }
            decoder.onError = { _ in pipeline.stats.update { $0.decodeErrors += 1 } }
            player.loop = loop
            player.onFinished = { [weak self] in Task { @MainActor in if case .fixture = self?.phase { self?.stopFixture(); self?.phase = .ready } } }
            pipeline.discontinuity()
            pipeline.stats.reset()
            fixture = (player, decoder)
            player.start(decoder: decoder)
            phase = .fixture(name)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func stopFixture() {
        fixture?.player.stop()
        fixture = nil
        if case .fixture = phase { phase = credentials.console == nil ? .needsSetup : .ready }
    }

    func shutdown() {
        teardown()
        server?.stop()
    }
}
