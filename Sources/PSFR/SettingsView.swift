import FGCore
import FGRemote
import SwiftUI

/// PSFR > Settings: every choice that persists, in one place.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: AppUpdater

    var body: some View {
        TabView {
            Form {
                Section {
                    StreamProfilePickers()
                } footer: {
                    Text("What the PS5 is asked to send. Changes apply the next time you press Start.").foregroundStyle(.secondary)
                }
                Section {
                    Button("Pair With a Console…") { model.showSetup = true; NSApp.windows.first { $0.identifier?.rawValue.contains("player") == true }?.makeKeyAndOrderFront(nil) }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Stream", systemImage: "play.tv") }

            Form {
                Section {
                    Toggle("Frame generation", isOn: Binding(get: { model.enhancement }, set: { model.setEnhancement($0) }))
                        .help("Generate in-between frames so 30 FPS gameplay is shown at 60 FPS. Off shows the stream untouched.")
                    PacingPicker(); OutputPicker(); GenerationSpeedPicker()
                }
                Section("Picture") {
                    ScalingPicker()
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Frame Generation", systemImage: "square.stack.3d.forward.dottedline") }

            Form {
                Section {
                    Toggle("Vibration", isOn: Binding(get: { model.vibration }, set: { model.setVibration($0) }))
                } footer: {
                    Text("Passes the game's vibration on to the controller connected to this Mac, at the strength set on the PS5.").foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Adaptive triggers", isOn: Binding(get: { model.adaptiveTriggers }, set: { model.setAdaptiveTriggers($0) }))
                } footer: {
                    Text("For a DualSense that is connected when you press Start. The PS5 then sends vibration in another form, which PSFR turns back into rumble. If vibration feels wrong, switch this off and press Start again.").foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Controller", systemImage: "gamecontroller") }

            Form {
                Section {
                    Toggle("Check for updates automatically", isOn: Binding(get: { updater.automaticChecks }, set: { updater.automaticChecks = $0 }))
                    Button("Check Now…") { updater.checkForUpdates() }
                } footer: {
                    if !updater.isConfigured { Text("This is a development build; it does not check for updates.").foregroundStyle(.secondary) }
                }
                .disabled(!updater.isConfigured)
            }
            .formStyle(.grouped)
            .tabItem { Label("Updates", systemImage: "arrow.down.circle") }

            PrivacySettings(telemetry: model.telemetry)
                .tabItem { Label("Privacy", systemImage: "hand.raised") }
        }
        .frame(width: 520, height: 420)
    }
}

struct PrivacySettings: View {
    @ObservedObject var telemetry: Telemetry
    @State private var showReport = false

    var body: some View {
        Form {
            Section {
                Toggle("Share anonymous performance statistics", isOn: $telemetry.enabled)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("After a session of a minute or longer, PSFR sends one report so the project can see how it performs on other Macs and networks: the app and macOS version, the Mac model, the display rate, the stream and frame generation settings, whether the connection was local or over the internet, how long the session ran, and timing figures such as frames shown per second, delay, generation time, frames lost, audio dropouts, round trip, heat and power source.")
                    Text("Never sent: your PlayStation account or sign-in, the console's name or address, anything that identifies this Mac or this copy of PSFR, what you play, and any picture, sound or input. Your internet address is not stored.")
                    if telemetry.endpoint == nil { Text("This is a development build; it sends nothing.") }
                    Link("Privacy details", destination: URL(string: "https://psfr.jeremybosma.nl/privacy")!)
                }
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Button("Show the Last Report…") { showReport = true }.disabled(telemetry.lastReport.isEmpty)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showReport) {
            VStack(alignment: .leading, spacing: 12) {
                Text("The last report sent from this Mac").font(.headline)
                ScrollView { Text(telemetry.lastReport).font(.system(.callout, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                HStack { Spacer(); Button("Done") { showReport = false }.keyboardShortcut(.defaultAction) }
            }
            .padding(18).frame(width: 440, height: 480)
        }
    }
}

struct StreamProfilePickers: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Group {
            Picker("Resolution", selection: $model.profile.height) { Text("1080p").tag(1080); Text("720p").tag(720); Text("540p").tag(540) }
            Picker("Stream rate", selection: $model.profile.fps) { Text("60 FPS").tag(60); Text("30 FPS").tag(30) }
            Picker("Codec", selection: $model.profile.codec) { Text("H.264").tag(VideoCodec.h264); Text("HEVC").tag(VideoCodec.hevc) }
            Picker("Bitrate", selection: $model.profile.bitrateKbps) { Text("10 Mbit/s").tag(10000); Text("15 Mbit/s").tag(15000); Text("25 Mbit/s").tag(25000); Text("35 Mbit/s").tag(35000) }
        }
        .onChange(of: model.profile) { _, p in
            model.profile.width = p.height * 16 / 9
            model.saveProfile()
        }
    }
}

struct PacingPicker: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Picker("Pacing", selection: Binding(get: { model.pacing }, set: { model.setPacing($0) })) {
            Text("Smooth").tag(Pacing.smooth)
            Text("Responsive").tag(Pacing.responsive)
        }
        .help("Smooth waits out more network jitter for even motion. Responsive cuts delay and shows more frames late on an uneven network.")
    }
}

struct OutputPicker: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Picker("Output", selection: Binding(get: { model.outputFPS }, set: { model.setOutputFPS($0) })) {
            Text("60 FPS").tag(60.0)
            Text("120 FPS (more delay)").tag(120.0)
        }
        .disabled((NSScreen.main?.maximumFramesPerSecond ?? 60) < 120)
        .help("120 FPS needs a 120 Hz display. A 30 FPS game gets three generated frames per picture instead of one: smoother motion, about 40 ms more delay, and the GPU works almost continuously. A 60 FPS game gets one generated frame per picture and about 15 ms more delay than with generation off.")
    }
}

struct GenerationSpeedPicker: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Picker("Generation speed", selection: Binding(get: { model.generationSpeedAutomatic ? "automatic" : model.generationSpeed.rawValue },
                                                      set: { v in if let s = GenerationSpeed(rawValue: v) { model.setGenerationSpeed(s) } else { model.setGenerationSpeedAutomatic() } })) {
            Text("Automatic (now \(model.generationSpeed == .fast ? "Fast" : "Power saving"))").tag("automatic")
            Text("Fast").tag(GenerationSpeed.fast.rawValue)
            Text("Fastest (most power)").tag(GenerationSpeed.fastest.rawValue)
            Text("Power saving (slower)").tag(GenerationSpeed.normal.rawValue)
        }
        .help("The GPU slows down when it idles between frames. Fast keeps it awake just before each frame is generated: about 9 ms less delay for about 5 W more power. Power saving leaves it alone. Automatic uses Fast on the power adapter and Power saving on battery.")
    }
}

struct ScalingPicker: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Picker("Scaling", selection: Binding(get: { model.sharpScaling }, set: { model.setSharpScaling($0) })) {
            Text("Sharp (Lanczos)").tag(true)
            Text("Standard (bilinear)").tag(false)
        }
        .help("How the 1080p picture is enlarged to the window. Sharp keeps edges and text crisper for well under a millisecond of GPU time per frame. It adds no detail that is not in the stream.")
    }
}
