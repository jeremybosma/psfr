import CChiakiShim
import FGCore
import Foundation

public struct ConsoleHost: Identifiable, Hashable {
    public var id: String { address }
    public var address: String
    public var name: String
    public var isPS5: Bool
    /// "ready", "standby", or "unknown".
    public var state: String
    public var runningApp: String
    public var hostID: String
}

public struct RegisteredConsole: Codable, Equatable {
    public var nickname: String
    public var address: String
    public var isPS5: Bool
    public var mac: String
    public var registKey: Data
    public var morning: Data
}

/// PlayStation Network tokens, needed only to reach the console over the internet.
public struct PSNTokens: Codable, Equatable {
    public var access: String
    public var refresh: String
    public var expires: Date
}

public struct StoredCredentials: Codable {
    /// The 8-byte PSN account ID, base64 encoded, as chiaki-ng uses it.
    public var accountID: String?
    public var console: RegisteredConsole?
    public var psn: PSNTokens?
    /// The console's PlayStation Network device identifier, learned the first time it is reached over the internet.
    public var consoleDUID: String?
    public init() {}
    public var isSignedIn: Bool { accountID != nil && psn != nil }
}

/// Pairing data lives in a file only this user can read. It is never logged or exported.
public enum CredentialStore {
    static var url: URL { ControlPath.directory.appendingPathComponent("credentials.json") }

    public static func load() -> StoredCredentials {
        guard let d = try? Data(contentsOf: url), let c = try? JSONDecoder().decode(StoredCredentials.self, from: d) else { return StoredCredentials() }
        return c
    }

    public static func save(_ c: StoredCredentials) {
        try? FileManager.default.createDirectory(at: ControlPath.directory, withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(c) else { return }
        FileManager.default.createFile(atPath: url.path, contents: d, attributes: [.posixPermissions: 0o600])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// PlayStation Network no longer accepts the stored sign-in; only a new sign-in fixes it.
public struct SignInExpired: Error {}

public struct RemoteError: Error, LocalizedError {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

/// Sony's own sign-in page. It yields the numeric account ID that console registration requires, and the tokens
/// PlayStation Network asks for when it connects this Mac to the console over the internet.
/// Client ID, secret, endpoints, and scopes are the ones chiaki-ng uses for the official Remote Play client.
public enum PSNAccount {
    static let clientID = "ba495a24-818c-472b-b12d-ff231c1b5745"
    static let clientSecret = "mvaiZkRsAsI1IBkY"
    static let scopes = "psn:clientapp%20referenceDataService:countryConfig.read%20pushNotification:webSocket.desktop.connect%20sessionManager:remotePlaySession.system.update"
    static let tokenURL = URL(string: "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/token")!
    public static let redirectPrefix = "https://remoteplay.dl.playstation.net/remoteplay/redirect"

    /// A fresh sign-in address. Each one carries a new client device identifier, which internet play requires.
    public static func loginURL() -> URL {
        var duid = [CChar](repeating: 0, count: 64)
        _ = fg_psn_client_duid(&duid, duid.count)
        return URL(string: "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/authorize?service_entity=urn:service-entity:psn&response_type=code&client_id=\(clientID)&redirect_uri=\(redirectPrefix)&scope=\(scopes)&request_locale=en_US&ui=pr&service_logo=ps&layout_type=popup&smcid=remoteplay&prompt=always&PlatformPrivacyWs1=minimal&duid=\(String(cString: duid))&")!
    }

    private static var basic: String { Data("\(clientID):\(clientSecret)".utf8).base64EncodedString() }

    /// Returns nil when PlayStation Network rejects the grant itself (HTTP 400 or 401).
    private static func requestTokens(_ grant: String) async throws -> PSNTokens? {
        var req = URLRequest(url: tokenURL)
        req.httpMethod = "POST"
        req.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data("\(grant)&scope=\(scopes)&redirect_uri=\(redirectPrefix)&".utf8)
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 400 || status == 401 { return nil }
        guard status == 200, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let access = json["access_token"] as? String, let refresh = json["refresh_token"] as? String
        else { throw RemoteError("PlayStation Network did not answer the sign-in request (HTTP \(status)). Try again in a moment.") }
        return PSNTokens(access: access, refresh: refresh, expires: Date().addingTimeInterval((json["expires_in"] as? NSNumber)?.doubleValue ?? 3600))
    }

    /// Exchanges the one-time code in the redirect URL for the account ID and the tokens.
    public static func signIn(fromRedirect redirect: String) async throws -> (accountID: String, tokens: PSNTokens) {
        guard let comps = URLComponents(string: redirect.trimmingCharacters(in: .whitespacesAndNewlines)),
              let code = comps.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty
        else { throw RemoteError("That address has no sign-in code. Copy the full address of the page that says \"redirect\".") }
        guard let tokens = try await requestTokens("grant_type=authorization_code&code=\(code)")
        else { throw RemoteError("PlayStation Network did not accept the sign-in code. Sign in again; each code works once.") }
        var info = URLRequest(url: tokenURL.appendingPathComponent(tokens.access))
        info.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        let (infoData, _) = try await URLSession.shared.data(for: info)
        guard let userID = ((try? JSONSerialization.jsonObject(with: infoData)) as? [String: Any])?["user_id"] as? String, let value = UInt64(userID)
        else { throw RemoteError("PlayStation Network did not return an account ID.") }
        var le = value.littleEndian
        return (withUnsafeBytes(of: &le) { Data($0) }.base64EncodedString(), tokens)
    }

    /// Returns tokens that are valid for at least another minute, refreshing them when needed.
    public static func fresh(_ tokens: PSNTokens) async throws -> PSNTokens {
        if tokens.expires.timeIntervalSinceNow > 60 { return tokens }
        guard let renewed = try await requestTokens("grant_type=refresh_token&refresh_token=\(tokens.refresh)")
        else { throw SignInExpired() }
        return renewed
    }
}

public struct PSNConsole: Hashable {
    public var name: String
    public var duid: String
    public var remotePlayEnabled: Bool
}

public enum PSNConsoles {
    /// The PS5 consoles PlayStation Network lists for the signed-in account.
    public static func list(token: String) throws -> [PSNConsole] {
        var devices = [fg_psn_device](repeating: fg_psn_device(), count: 8)
        var count: Int32 = 0
        let err = devices.withUnsafeMutableBufferPointer { fg_psn_list_devices(token, $0.baseAddress, 8, &count, nil) }
        guard err == 0 else { throw RemoteError("PlayStation Network did not return your consoles (\(String(cString: fg_error_string(err)))). Check this Mac's internet connection.") }
        func string<T>(_ tuple: T) -> String { withUnsafeBytes(of: tuple) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) } }
        return devices.prefix(Int(count)).map { PSNConsole(name: string($0.name), duid: string($0.duid), remotePlayEnabled: $0.remoteplay_enabled) }
    }
}

public enum ConsoleNetwork {
    private static func string<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// Looks for consoles on the local network, or asks one address directly.
    public static func discover(host: String? = nil, timeoutMs: Int = 1500) -> [ConsoleHost] {
        var hosts = [fg_host](repeating: fg_host(), count: 8)
        let n = hosts.withUnsafeMutableBufferPointer { fg_discover(host, Int32(timeoutMs), $0.baseAddress, 8, nil) }
        guard n > 0 else { return [] }
        return hosts.prefix(Int(n)).map { h in
            ConsoleHost(address: string(h.addr), name: string(h.name), isPS5: h.ps5, state: h.state == 1 ? "ready" : (h.state == 2 ? "standby" : "unknown"),
                        runningApp: string(h.app_name), hostID: string(h.id))
        }
    }

    public static func wake(_ console: RegisteredConsole) {
        console.registKey.withUnsafeBytes { _ = fg_wakeup(console.address, $0.bindMemory(to: UInt8.self).baseAddress, console.isPS5) }
    }

    /// Pairs with the console. `pin` is the 8-digit code from Settings > System > Remote Play > Pair Device.
    public static func register(address: String, isPS5: Bool, accountID: String, pin: String) throws -> RegisteredConsole {
        guard let account = Data(base64Encoded: accountID), account.count == 8 else { throw RemoteError("The account ID must be 8 bytes, base64 encoded.") }
        let digits = pin.filter { $0.isNumber }
        guard digits.count == 8, let pinValue = UInt32(digits) else { throw RemoteError("The pairing code has 8 digits.") }
        var result = fg_regist_result()
        let started = account.withUnsafeBytes { fg_regist(address, isPS5, $0.bindMemory(to: UInt8.self).baseAddress, pinValue, 20000, nil, &result) }
        guard started == 0 else { throw RemoteError("Could not start pairing: \(String(cString: fg_error_string(started)))") }
        switch result.result {
        case 0: break
        case 3: throw RemoteError("The console did not answer. Check that it is on, on the same network, and showing the pairing code.")
        default: throw RemoteError("The console refused the pairing. Check the code (it expires after a few minutes) and that you signed in with the console's account.")
        }
        let mac = withUnsafeBytes(of: result.mac) { $0.map { String(format: "%02x", $0) }.joined(separator: ":") }
        return RegisteredConsole(nickname: string(result.nickname), address: address, isPS5: result.ps5, mac: mac,
                                 registKey: withUnsafeBytes(of: result.regist_key) { Data($0) }, morning: withUnsafeBytes(of: result.morning) { Data($0) })
    }
}

public struct StreamProfile: Codable, Equatable {
    public var width = 1920, height = 1080
    public var fps = 60
    public var bitrateKbps = 15000
    public var codec = VideoCodec.h264
    public init() {}
}

/// How to reach the console over the internet instead of the local network.
public struct InternetRoute {
    public var token: String
    public var consoleDUID: String
    public var portGuessing: Bool
    public init(token: String, consoleDUID: String, portGuessing: Bool = false) { self.token = token; self.consoleDUID = consoleDUID; self.portGuessing = portGuessing }
}

/// Why an internet connection attempt stopped, in terms the person can act on.
public enum InternetFailure: Equatable {
    /// PlayStation Network refused or could not be reached.
    case network(String)
    /// PlayStation Network accepted the request but the console never answered.
    case consoleSilent
    /// The console answered, but no direct path through the two routers could be opened.
    case blocked(randomPorts: Bool, increment: Int)
    /// PlayStation Network answered but would not start a session with this console.
    case refused(String)
    case canceled
}

public enum SessionEvent {
    case progress(String)
    case internetFailed(InternetFailure)
    case connected
    case loginPinRequested(incorrect: Bool)
    case quit(reason: String, isError: Bool)
    case nickname(String)
}

/// One Remote Play session: libchiaki delivers encoded video and decoded audio, and takes controller state.
public final class RemoteSession {
    public let profile: StreamProfile
    public var onEvent: ((SessionEvent) -> Void)?
    public var onLog: ((String) -> Void)?
    /// Vibration the game asks for, 0...255 for the heavy and the light motor. Called on a network thread.
    public var onRumble: ((_ heavy: UInt8, _ light: UInt8) -> Void)?
    /// With a DualSense: vibration as sound (see `RumbleDriver.sound`), the strength set on the console, and trigger effects.
    /// Called on network threads.
    public var onVibrationSound: ((UnsafeRawBufferPointer) -> Void)?
    public var onVibrationStrength: ((Double) -> Void)?
    public var onTriggers: ((_ left: TriggerEffects.Raw, _ right: TriggerEffects.Raw) -> Void)?
    public var onTriggerStrength: ((Double) -> Void)?
    private var handle: OpaquePointer?
    private let decoder: VideoDecoder
    private let pipeline: FramePipeline
    private let audio: AudioPlayer
    private var frameIndex = 0
    private var needsKeyframe = false
    public private(set) var isHardwareDecoding = false
    public let isInternet: Bool
    private let connecting = DispatchGroup()
    private let stateLock = NSLock()
    private var closing = false

    public init(console: RegisteredConsole, accountID: String, profile: StreamProfile, pipeline: FramePipeline, audio: AudioPlayer, internet: InternetRoute? = nil, dualSense: Bool = false) throws {
        isInternet = internet != nil
        self.profile = profile; self.pipeline = pipeline; self.audio = audio
        decoder = VideoDecoder(codec: profile.codec)
        guard let account = Data(base64Encoded: accountID), account.count == 8, console.registKey.count == 16, console.morning.count == 16 else { throw RemoteError("Pairing data is incomplete. Pair with the console again.") }
        decoder.onFrame = { [weak self] pb, ctx, ms in
            guard let self else { return }
            self.pipeline.stats.sample("decode", ms: ms)
            self.isHardwareDecoding = self.decoder.isHardwareAccelerated
            self.pipeline.ingest(pb, context: ctx)
        }
        decoder.onError = { [weak self] _ in self?.pipeline.stats.update { $0.decodeErrors += 1 } }

        var connect = fg_connect()
        connect.ps5 = console.isPS5
        connect.width = Int32(profile.width); connect.height = Int32(profile.height)
        connect.fps = Int32(profile.fps); connect.bitrate_kbps = Int32(profile.bitrateKbps)
        connect.codec = profile.codec == .hevc ? 1 : 0
        connect.dualsense = dualSense
        withUnsafeMutableBytes(of: &connect.regist_key) { $0.copyBytes(from: console.registKey) }
        withUnsafeMutableBytes(of: &connect.morning) { $0.copyBytes(from: console.morning) }
        withUnsafeMutableBytes(of: &connect.psn_account_id) { $0.copyBytes(from: account) }

        var callbacks = fg_callbacks()
        callbacks.user = Unmanaged.passUnretained(self).toOpaque()
        callbacks.video = { buf, size, lost, _, user in
            Unmanaged<RemoteSession>.fromOpaque(user!).takeUnretainedValue().video(buf!, size, Int(lost))
        }
        callbacks.audio_settings = { channels, rate, user in
            Unmanaged<RemoteSession>.fromOpaque(user!).takeUnretainedValue().audio.configure(channels: Int(channels), sampleRate: Double(rate))
        }
        callbacks.audio = { buf, samples, user in
            Unmanaged<RemoteSession>.fromOpaque(user!).takeUnretainedValue().audio.push(buf!, frames: samples)
        }
        callbacks.event = { type, code, isError, text, user in
            let me = Unmanaged<RemoteSession>.fromOpaque(user!).takeUnretainedValue()
            let message = text.map { String(cString: $0) } ?? ""
            switch type {
            case FG_EVENT_CONNECTED: me.onEvent?(.connected)
            case FG_EVENT_LOGIN_PIN_REQUEST: me.onEvent?(.loginPinRequested(incorrect: code != 0))
            case FG_EVENT_QUIT: me.onEvent?(.quit(reason: message, isError: isError))
            case FG_EVENT_NICKNAME: me.onEvent?(.nickname(message))
            case FG_EVENT_RUMBLE: me.onRumble?(UInt8(truncatingIfNeeded: code >> 8), UInt8(truncatingIfNeeded: code))
            case FG_EVENT_VIBRATION_STRENGTH: me.onVibrationStrength?(RemoteSession.strength(code))
            case FG_EVENT_TRIGGER_STRENGTH: me.onTriggerStrength?(RemoteSession.strength(code))
            case FG_EVENT_FEC_FAILURE: me.pipeline.stats.update { $0.fecFailures += 1 }
            default: break
            }
        }
        callbacks.haptics = { buf, size, user in
            Unmanaged<RemoteSession>.fromOpaque(user!).takeUnretainedValue().onVibrationSound?(UnsafeRawBufferPointer(start: buf, count: size))
        }
        callbacks.triggers = { leftMode, left, rightMode, right, user in
            func raw(_ mode: UInt8, _ data: UnsafePointer<UInt8>?) -> TriggerEffects.Raw { .init(mode: mode, data: Array(UnsafeBufferPointer(start: data, count: 10))) }
            Unmanaged<RemoteSession>.fromOpaque(user!).takeUnretainedValue().onTriggers?(raw(leftMode, left), raw(rightMode, right))
        }
        callbacks.log = { level, msg, user in
            // Warnings and errors only; libchiaki's messages at these levels carry no keys or account data.
            guard level <= 2, let msg else { return }
            Unmanaged<RemoteSession>.fromOpaque(user!).takeUnretainedValue().onLog?(String(cString: msg))
        }
        connect.psn_port_guessing = internet?.portGuessing ?? false
        var err: Int32 = 0
        handle = console.address.withCString { host -> OpaquePointer? in
            connect.host = host
            guard let internet else { return fg_session_create(&connect, &callbacks, &err) }
            return internet.token.withCString { token in
                // Test hook: address a console that does not exist, which is what a switched-off console looks like from here.
                let target = ProcessInfo.processInfo.environment["FG_TEST_UNREACHABLE_CONSOLE"] == nil ? internet.consoleDUID
                    : String(internet.consoleDUID.dropLast(8)) + String(internet.consoleDUID.suffix(8).reversed())
                return target.withCString { duid in
                    connect.psn_token = token; connect.console_duid = duid
                    return fg_session_create(&connect, &callbacks, &err)
                }
            }
        }
        guard handle != nil else { throw RemoteError("Could not create the session: \(String(cString: fg_error_string(err)))") }
    }

    deinit { close() }

    /// Medium and weak follow chiaki-ng.
    private static func strength(_ code: Int32) -> Double { [0: 0, 1: 1, 2: 0.5, 3: 0.33][code] ?? 1 }

    public func start() throws {
        guard let handle else { return }
        guard isInternet else {
            let err = fg_session_start(handle)
            guard err == 0 else { throw RemoteError("Could not start the session: \(String(cString: fg_error_string(err)))") }
            return
        }
        // Opening a path through both routers takes several seconds and blocks, so it runs on its own thread.
        connecting.enter()
        Thread.detachNewThread { [weak self] in
            var stage: Int32 = 0
            let err = fg_session_psn_connect(handle, &stage)
            var increment: Int32 = -1
            var random = false
            _ = fg_session_psn_nat(handle, &increment, &random)
            var started: Int32 = 0
            if err == 0 { started = fg_session_start(handle) }
            let me = self
            me?.stateLock.lock(); let closing = me?.closing ?? true; me?.stateLock.unlock()
            me?.connecting.leave()
            guard let me, !closing else { return }
            if err == 0, started == 0 { me.onEvent?(.progress("Opening the video connection…")); return }
            let name = String(cString: fg_error_string(err == 0 ? started : err))
            let failure: InternetFailure
            switch (err, stage) {
            case (14, _): failure = .canceled // CHIAKI_ERR_CANCELED
            case (8, _), (15, 3): failure = .consoleSilent // CHIAKI_ERR_HOST_DOWN, or a timeout waiting for the console
            case (_, 4): failure = .blocked(randomPorts: random, increment: Int(increment))
            case (_, 3): failure = .refused(name)
            default: failure = .network("step \(stage + 1) of 5 failed: \(name)")
            }
            me.onEvent?(.internetFailed(failure))
        }
    }

    /// Stops the session and waits for libchiaki's threads. Must not be called from one of its callbacks.
    public func close() {
        guard let h = handle else { return }
        handle = nil
        stateLock.lock(); closing = true; stateLock.unlock()
        if isInternet { fg_session_psn_cancel(h); connecting.wait() }
        fg_session_destroy(h)
        decoder.invalidate()
    }

    public func setController(_ s: ControllerState) {
        guard let handle else { return }
        fg_session_set_controller(handle, s.buttons, s.l2, s.r2, s.lx, s.ly, s.rx, s.ry)
    }

    /// Answers `loginPinRequested`. libchiaki keeps the code out of its log, also when FG_SESSION_LOG is set.
    public func setLoginPin(_ pin: String) { if let handle { _ = fg_session_set_login_pin(handle, pin) } }

    public var roundTripMs: Double { handle.map { Double(fg_session_rtt_us($0)) / 1000 } ?? 0 }

    private func video(_ buf: UnsafePointer<UInt8>, _ size: Int, _ lost: Int) -> Bool {
        let arrival = Clock.now()
        if lost > 0 {
            frameIndex += lost
            pipeline.stats.update { $0.networkFramesLost += lost }
        }
        let context = FrameContext(index: frameIndex, streamFPS: Double(profile.fps), arrival: arrival, encodedBytes: size)
        frameIndex += 1
        return decoder.decode(UnsafeBufferPointer(start: buf, count: size), context: context)
    }
}
