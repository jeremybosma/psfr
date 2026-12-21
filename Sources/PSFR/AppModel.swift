import AppKit
import IOKit.ps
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
        case needsSetup, ready, connecting(String), streaming, failed(String)
        var label: String {
            switch self {
            case .needsSetup: return "Not paired"
            case .ready: return "Ready"
            case .connecting(let m): return m
            case .streaming: return "Connected"
            case .failed: return "Disconnected"
            }
        }
    }

    @Published var phase: Phase = .ready { didSet { phaseChanged(from: oldValue) } }
    /// Set while the console waits for its login passcode.
    @Published private(set) var passcode: PasscodePrompt?
    @Published var enhancement = true
    @Published var stats = StatsSnapshot()
    @Published var input = InputStatus()
    @Published var audioStatus = AudioStatus()
    @Published var credentials = CredentialStore.load()
    @Published var profile = StreamProfile()
    @Published var showDiagnostics = false
    @Published var showSetup = false
    @Published var linkNoticeDismissed = false
    /// What the current or last session asked the console for; `profile` is what the next one will ask for.
    private(set) var streamProfile = StreamProfile()
    /// The bitrate whose lower alternative was turned down, so it is not suggested again.
    private var declinedBitrateKbps = UserDefaults.standard.integer(forKey: "declinedBitrateKbps")
    @Published var inferenceScale = 1.0
    @Published private(set) var vibration = UserDefaults.standard.object(forKey: "vibration") as? Bool ?? true
    /// Whether the console is told about a connected DualSense, which adaptive triggers need. It then sends vibration in another form too.
    @Published private(set) var adaptiveTriggers = UserDefaults.standard.object(forKey: "adaptiveTriggers") as? Bool ?? true
    @Published var outputFPS = 60.0
    @Published var sharpScaling = true
    @Published var pacing = Pacing.smooth
    @Published var generationSpeed = GenerationSpeed.fast
    /// Automatic: Fast on the power adapter, Power saving on battery, where the extra 5 W costs running time.
    @Published var generationSpeedAutomatic = true

    nonisolated static var onBattery: Bool {
        if ProcessInfo.processInfo.environment["FG_TEST_ON_BATTERY"] != nil { return true }
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        return (IOPSGetProvidingPowerSourceType(info).takeUnretainedValue() as String) == kIOPMBatteryPowerKey
    }
    @Published var rttMs = 0.0
    @Published var hardwareDecode = false
    @Published var muted = false
    @Published var messages: [String] = []
    /// Which path the current or last session used.
    enum Route: String { case none = "", local, internet }
    @Published var route = Route.none
    private var pendingInternet: (console: RegisteredConsole, account: String, tokens: PSNTokens, profile: StreamProfile, portGuessing: Bool)?

    nonisolated let pipeline = FramePipeline(enhancement: true, outputFPS: 60)
    nonisolated let mixer = InputMixer()
    nonisolated let audio = AudioPlayer()
    nonisolated let box = SessionBox()
    nonisolated let rumble = RumbleDriver()
    private let displayHold = DisplayHold()
    private(set) var gamepad: Gamepad?
    var keyboard: KeyboardPad?
    @Published var showKeys = false
    let telemetry = Telemetry()
    private var server: ControlServer?
    private var timer: Timer?

    init() {
        if let d = UserDefaults.standard.data(forKey: "profile"), let p = try? JSONDecoder().decode(StreamProfile.self, from: d) { profile = p }
        if let p = UserDefaults.standard.string(forKey: "pacing").flatMap(Pacing.init(rawValue:)) { pacing = p; pipeline.setPacing(p) }
        if let s = UserDefaults.standard.string(forKey: "generationSpeed").flatMap(GenerationSpeed.init(rawValue:)) { generationSpeed = s; generationSpeedAutomatic = false }
        else { generationSpeed = Self.onBattery ? .normal : .fast }
        pipeline.setGenerationSpeed(generationSpeed)
        if UserDefaults.standard.object(forKey: "sharpScaling") != nil { setSharpScaling(UserDefaults.standard.bool(forKey: "sharpScaling")) }
        if UserDefaults.standard.double(forKey: "outputFPS") == 120, (NSScreen.main?.maximumFramesPerSecond ?? 60) >= 120 { setOutputFPS(120) }
        phase = credentials.console == nil || !credentials.isSignedIn ? .needsSetup : .ready
        gamepad = Gamepad(mixer: mixer, rumble: rumble, vibrates: vibration, adaptsTriggers: adaptiveTriggers)
        gamepad?.onLag = { [pipeline] ms in pipeline.stats.sample("padLag", ms: ms) }
        if ProcessInfo.processInfo.environment["FG_MEASURE_MAIN"] != nil {
            // Diagnostic: how long work queued on the main thread waits, sampled every 10 ms.
            let t = Thread { [pipeline] in
                while true {
                    let sent = Clock.now()
                    DispatchQueue.main.async { pipeline.stats.sample("mainLag", ms: (Clock.now() - sent) * 1000) }
                    usleep(10_000)
                }
            }
            t.start()
        }
        keyboard = KeyboardPad(mixer: mixer) { [weak self] in
            return self?.phase == .streaming
        }
        mixer.onState = { [box] state in box.get()?.setController(state) }
        let s = ControlServer(handler: { [weak self] req, client in self?.handle(req, client: client) ?? ["ok": false, "error": "shutting down"] },
                              onDisconnect: { [mixer] client in mixer.ownerDisconnected(client) })
        do { try s.start(); server = s } catch { note("Control socket unavailable: \(error.localizedDescription)") }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
        let args = CommandLine.arguments
        if args.contains("--connect") {
            DispatchQueue.main.async { self.connect() }
        }
    }

    var blockedBeforeRetry: InternetFailure?
    /// A console waking from rest mode often misses the first attempt and answers the second, so one silent attempt is retried.
    var retriedSilentConsole = false

    /// Everything that must hold only while a game streams follows the phase, so no way of ending a session can miss it.
    private func phaseChanged(from old: Phase) {
        let streaming = phase == .streaming
        if case .connecting = phase {} else { passcode = nil }
        guard streaming != (old == .streaming) else { return }
        displayHold.set(streaming)
        rumble.setPlaying(streaming)
        gamepad?.isPlaying = streaming
    }

    func note(_ m: String) {
        messages.append(m)
        if messages.count > 200 { messages.removeFirst(messages.count - 200) }
    }

    private func refresh() {
        followPowerSource()
        // Publishing redraws the interface, so the measurements are only refreshed while there is something to measure or show.
        if isActive || showDiagnostics { stats = pipeline.stats.snapshot(); audioStatus = audio.snapshot }
        let status = mixer.status
        if status != input { input = status }
        if let s = box.get() { rttMs = s.roundTripMs; hardwareDecode = s.isHardwareDecoding }
        audio.setVideoDelay(seconds: enhancement ? stats.targetDelayMs / 1000 : 0)
        audio.muted = muted
        // With no picture coming in, a message that would end a vibration is not coming either.
        if phase == .streaming, stats.streamFPS == 0 { rumble.silence() }
        if phase == .streaming { telemetry.tick(stats: stats, audio: audioStatus, rttMs: rttMs) }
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

    func setGenerationSpeed(_ s: GenerationSpeed) {
        generationSpeed = s
        generationSpeedAutomatic = false
        pipeline.setGenerationSpeed(s)
        UserDefaults.standard.set(s.rawValue, forKey: "generationSpeed")
    }

    func setGenerationSpeedAutomatic() {
        generationSpeedAutomatic = true
        UserDefaults.standard.removeObject(forKey: "generationSpeed")
        followPowerSource()
    }

    private func followPowerSource() {
        guard generationSpeedAutomatic else { return }
        let want: GenerationSpeed = Self.onBattery ? .normal : .fast
        if want != generationSpeed { generationSpeed = want; pipeline.setGenerationSpeed(want) }
    }

    func setSharpScaling(_ on: Bool) {
        sharpScaling = on
        PresentTuning.sharpScaling = on
        UserDefaults.standard.set(on, forKey: "sharpScaling")
    }

    func setVibration(_ on: Bool) {
        vibration = on
        gamepad?.vibrates = on
        UserDefaults.standard.set(on, forKey: "vibration")
    }

    func setAdaptiveTriggers(_ on: Bool) {
        adaptiveTriggers = on
        gamepad?.adaptsTriggers = on
        UserDefaults.standard.set(on, forKey: "adaptiveTriggers")
    }

    func setOutputFPS(_ fps: Double) {
        outputFPS = fps
        pipeline.setOutputFPS(fps)
        // Presenting on every refresh leaves the compositor less room than every second one.
        PresentTuning.chooseAfter = fps > 90 ? 0.1 : 0.5
        UserDefaults.standard.set(fps, forKey: "outputFPS")
    }

    func setInferenceScale(_ s: Double) {
        inferenceScale = s
        pipeline.setInferenceScale(s)
    }

    /// A lower bitrate worth trying while the link is poor. It is only ever a suggestion: nothing changes unless the person accepts it.
    var suggestedBitrateKbps: Int? {
        stats.link.suggestedBitrate(streamKbps: streamProfile.bitrateKbps, defaultKbps: StreamProfile().bitrateKbps, declinedKbps: declinedBitrateKbps)
    }

    func useSuggestedBitrate() {
        guard let kbps = suggestedBitrateKbps else { return }
        profile.bitrateKbps = kbps
        saveProfile()
    }

    func dismissLinkNotice() {
        if let kbps = suggestedBitrateKbps, profile.bitrateKbps > kbps {
            declinedBitrateKbps = streamProfile.bitrateKbps
            UserDefaults.standard.set(declinedBitrateKbps, forKey: "declinedBitrateKbps")
        }
        linkNoticeDismissed = true
    }

    func saveProfile() {
        if let d = try? JSONEncoder().encode(profile) { UserDefaults.standard.set(d, forKey: "profile") }
    }

    func saveCredentials() {
        CredentialStore.save(credentials)
        if credentials.console == nil || !credentials.isSignedIn { if phase == .ready { phase = .needsSetup } } else if phase == .needsSetup { phase = .ready }
    }

    var isActive: Bool {
        switch phase { case .streaming, .connecting: return true; default: return false }
    }

    // MARK: Live session

    func connect() {
        guard let console = credentials.console, let account = credentials.accountID, let tokens = credentials.psn else { showSetup = true; return }
        guard box.get() == nil else { return }
        route = .none
        blockedBeforeRetry = nil; retriedSilentConsole = false
        phase = .connecting("Looking for \(console.nickname) on this network…")
        let profile = profile
        Task.detached { [weak self] in
            // The stored address first, then a broadcast in case the console's address changed. A console that answers
            // under another name is someone else's, which matters when two homes use the same address range.
            func mine(_ hosts: [ConsoleHost]) -> ConsoleHost? { hosts.first { $0.name == console.nickname } }
            var host = mine(ConsoleNetwork.discover(host: console.address, timeoutMs: 1000)) ?? mine(ConsoleNetwork.discover(timeoutMs: 1500))
            var local = console
            if let h = host { local.address = h.address }
            if host?.state == "standby" {
                await MainActor.run { [weak self] in self?.phase = .connecting("Waking \(console.nickname)…") }
                ConsoleNetwork.wake(local)
                for _ in 0..<40 where host?.state != "ready" {
                    host = mine(ConsoleNetwork.discover(host: local.address, timeoutMs: 1500))
                }
                // The console needs a moment after it reports ready before it accepts a session.
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
            let found = host, target = local
            await MainActor.run { [weak self] in
                guard let self, case .connecting = self.phase else { return }
                if found?.state == "ready" {
                    if target.address != console.address { self.credentials.console = target; self.saveCredentials() }
                    self.startSession(console: target, account: account, profile: profile, internet: nil)
                } else if found != nil {
                    self.phase = .failed("\(console.nickname) did not wake up.")
                } else {
                    self.connectOverInternet(console: console, account: account, tokens: tokens, profile: profile, portGuessing: false)
                }
            }
        }
    }

    /// The console is not on this network, so PlayStation Network is asked to introduce the two sides.
    private func connectOverInternet(console: RegisteredConsole, account: String, tokens: PSNTokens, profile: StreamProfile, portGuessing: Bool) {
        phase = .connecting("\(console.nickname) is not on this network. Asking PlayStation Network…")
        let knownDUID = credentials.consoleDUID
        Task.detached { [weak self] in
            do {
                let fresh = try await PSNAccount.fresh(tokens)
                let listed = try PSNConsoles.list(token: fresh.access)
                let match = listed.first { $0.name == console.nickname } ?? listed.first { $0.duid == knownDUID } ?? (listed.count == 1 ? listed.first : nil)
                await MainActor.run { [weak self] in
                    guard let self, case .connecting = self.phase else { return }
                    if fresh != tokens { self.credentials.psn = fresh; self.saveCredentials() }
                    guard let match else {
                        self.phase = .failed(listed.isEmpty
                            ? "PlayStation Network lists no PS5 for this account. Check that you signed in with the same account as on the console."
                            : "PlayStation Network lists \(listed.map(\.name).joined(separator: ", ")), but not \(console.nickname).")
                        return
                    }
                    guard match.remotePlayEnabled else {
                        self.phase = .failed("PlayStation Network says Remote Play is switched off on \(match.name). It has to be switched on at the console: Settings → System → Remote Play → Enable Remote Play.")
                        return
                    }
                    self.credentials.consoleDUID = match.duid
                    self.saveCredentials()
                    self.phase = .connecting(portGuessing ? "Trying again with port guessing…" : "Connecting to \(console.nickname) over the internet…")
                    self.pendingInternet = (console, account, fresh, profile, portGuessing)
                    self.startSession(console: console, account: account, profile: profile, internet: InternetRoute(token: fresh.access, consoleDUID: match.duid, portGuessing: portGuessing))
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, case .connecting = self.phase else { return }
                    if error is SignInExpired {
                        self.credentials.psn = nil
                        self.saveCredentials()
                        self.phase = .failed("Your PlayStation sign-in has expired. Choose Set Up and sign in.")
                    } else {
                        self.phase = .failed(error.localizedDescription)
                    }
                }
            }
        }
    }

    private func startSession(console: RegisteredConsole, account: String, profile: StreamProfile, internet: InternetRoute?) {
        if internet == nil { phase = .connecting("Connecting to \(console.nickname)…") }
        do {
            let session = try RemoteSession(console: console, accountID: account, profile: profile, pipeline: pipeline, audio: audio, internet: internet, dualSense: gamepad?.announcesDualSense == true)
            // A session that was already given up still reports its end, which must not touch the one started after it.
            session.onEvent = { [weak self, weak session] event in
                Task { @MainActor in
                    guard let self, let session, self.box.get() === session else { return }
                    self.handleEvent(event)
                }
            }
            session.onRumble = { [rumble] heavy, light in rumble.message(heavy: heavy, light: light) }
            session.onVibrationSound = { [rumble] in rumble.sound($0) }
            session.onVibrationStrength = { [rumble] in rumble.setStrength($0) }
            session.onTriggers = { [weak self, weak session] left, right in
                Task { @MainActor in
                    guard let self, let session, self.box.get() === session else { return }
                    self.gamepad?.setTriggers(left: left, right: right)
                }
            }
            session.onTriggerStrength = { [weak self, weak session] power in
                Task { @MainActor in
                    guard let self, let session, self.box.get() === session else { return }
                    self.gamepad?.setTriggerStrength(power)
                }
            }
            session.onLog = { [weak self] line in Task { @MainActor in self?.note(line) } }
            pipeline.discontinuity()
            pipeline.stats.reset()
            box.set(session)
            streamProfile = profile
            route = internet == nil ? .local : .internet
            try session.start()
        } catch {
            teardown()
            phase = .failed(error.localizedDescription)
        }
    }

    private func handleEvent(_ event: SessionEvent) {
        switch event {
        case .progress(let message):
            if case .connecting = phase { phase = .connecting(message) }
        case .internetFailed(let failure):
            let pending = pendingInternet
            teardown()
            let name = credentials.console?.nickname ?? "The PS5"
            // A retry with port guessing that gets no answer still means "blocked": the console answered the first attempt moments ago.
            var failure = failure
            if failure == .consoleSilent, let p = pending, p.portGuessing, let b = blockedBeforeRetry { failure = b }
            switch failure {
            case .canceled:
                phase = .ready
            case .consoleSilent:
                if let p = pending, !p.portGuessing, !retriedSilentConsole {
                    retriedSilentConsole = true
                    note("The console did not answer; trying once more in case it was waking up.")
                    connectOverInternet(console: p.console, account: p.account, tokens: p.tokens, profile: p.profile, portGuessing: false)
                    return
                }
                phase = .failed("PlayStation Network accepted the request, but \(name) did not answer within 30 seconds. It is switched off completely, has no internet connection, or is in rest mode without \"Stay Connected to the Internet\" and \"Enable Turning On PS5 from Network\" (Settings → System → Power Saving → Features Available in Rest Mode). Nothing can switch it on from here; someone at home has to press its power button.")
            case .blocked(let random, let increment):
                if let p = pending, !p.portGuessing {
                    blockedBeforeRetry = failure
                    note("Direct path blocked (router port pattern: \(random ? "random" : "step \(increment)")); retrying with port guessing.")
                    connectOverInternet(console: p.console, account: p.account, tokens: p.tokens, profile: p.profile, portGuessing: true)
                    return
                }
                phase = .failed("\(name) is on and answered through PlayStation Network, but no direct path could be opened between this network and your home network. "
                    + (random ? "The router here gives every connection an unpredictable port (a symmetric NAT), which Remote Play cannot pass." : "The router here or at home blocked the connection \(increment >= 0 ? " (its ports step by \(increment))" : "").")
                    + " Try another connection for this Mac, such as a phone hotspot.")
            case .refused(let detail):
                phase = .failed("PlayStation Network would not start a Remote Play session with \(name) (\(detail)). This Mac's internet connection is working. The console may no longer be linked to this account for Remote Play: open Set Up and pair it again when you are on the same network.")
            case .network(let detail):
                phase = .failed("PlayStation Network did not set up the connection (\(detail)). Check this Mac's internet connection and try again.")
            }
            note("Internet connection failed: \(failure)")
        case .connected:
            phase = .streaming
            mixer.setStreamActive(true)
            telemetry.begin(stats: pipeline.stats.snapshot(), audio: audio.snapshot)
            linkNoticeDismissed = false
        case .loginPinRequested(let incorrect):
            guard case .connecting = phase else { return }
            phase = .connecting("\(credentials.console?.nickname ?? "The PS5") asks for your login passcode")
            passcode = PasscodePrompt(incorrect: incorrect)
        case .quit(let reason, let isError):
            telemetry.end(reason: isError ? "error" : "user", model: self)
            teardown()
            phase = isError ? .failed(reason) : .ready
            note("Session ended: \(reason)")
        case .nickname:
            break
        }
    }

    func submitPasscode(_ code: String) {
        guard let session = box.get(), let accepted = passcode?.submit(code) else { return }
        session.setLoginPin(accepted)
    }

    /// Returns input to neutral first, then releases the session off the main thread (closing joins libchiaki's threads).
    private func teardown() {
        mixer.setStreamActive(false)
        keyboard?.releaseAll()
        pendingInternet = nil
        passcode = nil
        let s = box.get()
        box.set(nil)
        s?.setController(.neutral)
        audio.stop()
        if let s { DispatchQueue.global().async { s.close() } }
        pipeline.discontinuity()
    }

    func disconnect() {
        telemetry.end(reason: "user", model: self)
        teardown()
        phase = credentials.console == nil || !credentials.isSignedIn ? .needsSetup : .ready
    }

    func shutdown() {
        telemetry.end(reason: "quit", model: self, wait: true)
        teardown()
        rumble.stopNow()
        gamepad?.isPlaying = false
        displayHold.set(false)
        server?.stop()
    }
}
