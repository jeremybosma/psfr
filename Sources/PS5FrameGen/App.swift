import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { onTerminate?() }
}

@main
struct PS5FrameGenApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("PS5 Frame Gen", id: "player") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 800, minHeight: 450)
                .onAppear { delegate.onTerminate = { [model] in model.shutdown() } }
        }
        .defaultSize(width: 1280, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {}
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
    }
}
