import AppKit
import Sparkle
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let aboutNotice = "A Remote Play player with frame generation for Apple silicon.\n\nPSFR is an unofficial project. It is not affiliated with, endorsed by, or sponsored by Sony Interactive Entertainment or Rockstar Games. PlayStation, PS5, DualSense and Remote Play are trademarks of Sony Interactive Entertainment; Grand Theft Auto is a trademark of Take-Two Interactive and Rockstar Games.\n\nFree software under AGPL-3.0-only. It links libchiaki from chiaki-ng; see the Licenses folder inside the app."
    var onTerminate: (() -> Void)?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { onTerminate?() }
}

/// Automatic updates through Sparkle. Only a packaged release carries a feed address and key, so a development build never checks.
@MainActor
final class AppUpdater: ObservableObject {
    private let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    let isConfigured: Bool

    init() {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        let feed = URL(string: Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? "")
        isConfigured = Data(base64Encoded: key)?.count == 32 && feed?.scheme == "https"
        if isConfigured { controller.startUpdater() }
    }

    func checkForUpdates() { controller.checkForUpdates(nil) }

    var automaticChecks: Bool {
        get { isConfigured && controller.updater.automaticallyChecksForUpdates }
        set { objectWillChange.send(); controller.updater.automaticallyChecksForUpdates = newValue }
    }
}

@main
struct PSFRApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    @StateObject private var updater = AppUpdater()

    init() {
        // A write to a connection the console has already closed must fail with an error, not end the app.
        signal(SIGPIPE, SIG_IGN)
    }

    var body: some Scene {
        Window("PSFR", id: "player") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 800, minHeight: 450)
                .onAppear { delegate.onTerminate = { [model] in model.shutdown() } }
        }
        .defaultSize(width: 1280, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button("About PSFR") {
                    NSApp.orderFrontStandardAboutPanel(options: [
                        .applicationName: "PSFR",
                        .credits: NSAttributedString(string: AppDelegate.aboutNotice, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor]),
                    ])
                    NSApp.activate(ignoringOtherApps: true)
                }
                Button("Check for Updates…") { updater.checkForUpdates() }.disabled(!updater.isConfigured)
            }
            CommandMenu("Playback") {
                Button(model.isActive ? "Stop" : "Start") { model.isActive ? model.disconnect() : model.connect() }.keyboardShortcut("r")
                Button(model.enhancement ? "Turn Frame Generation Off" : "Turn Frame Generation On") { model.setEnhancement(!model.enhancement) }.keyboardShortcut("e")
                Button("Diagnostics") { model.showDiagnostics.toggle() }.keyboardShortcut("d")
                Divider()
                Button(model.input.emergencyStop ? "Resume Keyboard and Agent Input" : "Stop Keyboard and Agent Input") {
                    model.input.emergencyStop ? model.mixer.resume() : model.mixer.emergencyStop()
                }.keyboardShortcut(".", modifiers: [.command])
                Button("Keyboard Controls") { model.showKeys = true }.keyboardShortcut("k")
                Button("Pair With a Console…") { model.showSetup = true }
            }
        }
        Settings {
            SettingsView().environmentObject(model).environmentObject(updater)
        }
    }
}
