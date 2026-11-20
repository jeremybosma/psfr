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

public struct StoredCredentials: Codable {
    /// The 8-byte PSN account ID, base64 encoded, as chiaki-ng uses it.
    public var accountID: String?
    public var console: RegisteredConsole?
    public init() {}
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

public struct RemoteError: Error, LocalizedError {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

/// Sony's own sign-in page, used once to learn the numeric account ID that console registration requires.
/// Client ID, secret, and endpoints are the ones chiaki-ng's psn-account-id.py uses for the official Remote Play client.
public enum PSNAccount {
    static let clientID = "ba495a24-818c-472b-b12d-ff231c1b5745"
    static let clientSecret = "mvaiZkRsAsI1IBkY"
    public static let redirectPrefix = "https://remoteplay.dl.playstation.net/remoteplay/redirect"
    public static var loginURL: URL {
        URL(string: "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/authorize?service_entity=urn:service-entity:psn&response_type=code&client_id=\(clientID)&redirect_uri=\(redirectPrefix)&scope=psn:clientapp&request_locale=en_US&ui=pr&service_logo=ps&layout_type=popup&smcid=remoteplay&prompt=always&PlatformPrivacyWs1=minimal&")!
    }

    /// Exchanges the one-time code in the redirect URL for the account ID. The token is used once and discarded.
    public static func accountID(fromRedirect redirect: String) async throws -> String {
        guard let comps = URLComponents(string: redirect.trimmingCharacters(in: .whitespacesAndNewlines)),
              let code = comps.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty
        else { throw RemoteError("That address has no sign-in code. Copy the full address of the page that says \"redirect\".") }
        let basic = Data("\(clientID):\(clientSecret)".utf8).base64EncodedString()
        var req = URLRequest(url: URL(string: "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/token")!)
        req.httpMethod = "POST"
        req.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data("grant_type=authorization_code&code=\(code)&redirect_uri=\(redirectPrefix)&".utf8)
        let (tokenData, tokenResponse) = try await URLSession.shared.data(for: req)
        guard (tokenResponse as? HTTPURLResponse)?.statusCode == 200,
              let token = ((try? JSONSerialization.jsonObject(with: tokenData)) as? [String: Any])?["access_token"] as? String
        else { throw RemoteError("PlayStation Network did not accept the sign-in code. Sign in again; each code works once.") }
        var info = URLRequest(url: URL(string: "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/token/\(token)")!)
        info.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        let (infoData, _) = try await URLSession.shared.data(for: info)
        guard let userID = ((try? JSONSerialization.jsonObject(with: infoData)) as? [String: Any])?["user_id"] as? String, let value = UInt64(userID)
        else { throw RemoteError("PlayStation Network did not return an account ID.") }
        var le = value.littleEndian
        return withUnsafeBytes(of: &le) { Data($0) }.base64EncodedString()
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

public enum SessionEvent {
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
    private var handle: OpaquePointer?
    private let decoder: VideoDecoder
    private let pipeline: FramePipeline
    private let audio: AudioPlayer
    private var frameIndex = 0
    private var needsKeyframe = false
    public private(set) var isHardwareDecoding = false

    public init(console: RegisteredConsole, accountID: String, profile: StreamProfile, pipeline: FramePipeline, audio: AudioPlayer) throws {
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
        connect.dualsense = false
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
            default: break
            }
        }
        callbacks.log = { level, msg, user in
            // Warnings and errors only; libchiaki's messages at these levels carry no keys or account data.
            guard level <= 2, let msg else { return }
            Unmanaged<RemoteSession>.fromOpaque(user!).takeUnretainedValue().onLog?(String(cString: msg))
        }
        var err: Int32 = 0
        handle = console.address.withCString { host -> OpaquePointer? in
            connect.host = host
            return fg_session_create(&connect, &callbacks, &err)
        }
        guard handle != nil else { throw RemoteError("Could not create the session: \(String(cString: fg_error_string(err)))") }
    }

    deinit { close() }

    public func start() throws {
        guard let handle else { return }
        let err = fg_session_start(handle)
        guard err == 0 else { throw RemoteError("Could not start the session: \(String(cString: fg_error_string(err)))") }
    }

    /// Stops the session and waits for libchiaki's threads. Must not be called from one of its callbacks.
    public func close() {
        guard let h = handle else { return }
        handle = nil
        fg_session_destroy(h)
        decoder.invalidate()
    }

    public func setController(_ s: ControllerState) {
        guard let handle else { return }
        fg_session_set_controller(handle, s.buttons, s.l2, s.r2, s.lx, s.ly, s.rx, s.ry)
    }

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
