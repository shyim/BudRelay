import SwiftUI
import CoreBluetooth

struct DeviceCommands: View {
    @EnvironmentObject private var connection: EarbudConnection
    @ObservedObject var audio: DeviceManager
    @ObservedObject var scanner: FastPairManager
    @ObservedObject var sony: SonyControls
    @ObservedObject var navigation: Navigation
    @ObservedObject var switching: AutomaticSwitching
    @Environment(\.openWindow) private var openWindow

    private func adjust(_ difference: Float) {
        guard let volume = audio.volume, let output = audio.output else { return }
        audio.setVolume(min(1, max(0, volume + difference)), on: output)
    }

    var body: some View {
        Button("Show Audio Controls") { navigation.showDevices(false, using: openWindow) }
            .keyboardShortcut("1")
            .disabled(audio.output == nil && !audio.ldacActive)
        Button("Show Devices") { navigation.showDevices(true, using: openWindow) }
            .keyboardShortcut("2")
        Button(scanner.isScanning ? "Stop Scan" : "Scan for Devices") {
            if scanner.isScanning {
                scanner.stopScanning()
            } else {
                navigation.showDevices(true, using: openWindow)
                scanner.startScanning()
            }
        }
        .disabled(scanner.bluetoothState != .poweredOn)
        .keyboardShortcut("r")
        if connection.destination != nil && !audio.ldacActive {
            Button("Use This Mac") { connection.useThisMac() }
                .keyboardShortcut("m", modifiers: [.option, .command, .shift])
                .disabled(!connection.canReconnect)
            ReconnectButton(selected: audio.output?.canMonitor == true)
        }
        Button("Device Info…") { openWindow(id: "info") }
            .keyboardShortcut("5")
        Button("Earbud Settings…") { openWindow(id: "earbuds") }
            .keyboardShortcut("6")
            .disabled(audio.ldacActive || !sony.extendedControls)
        Button("Find My Earbuds…") { openWindow(id: "find") }
            .disabled(!sony.canFind(audio.output))
        Button("Customize Sound…") { openWindow(id: "sound") }
            .keyboardShortcut("4")
            .disabled(!sony.extendedControls || !sony.hasSoundControls)
        #if BUDRELAY_LDAC
        if audio.ldacActive || audio.output.map({ sony.canUseLDAC(on: $0) }) == true {
            LDACControl(audio: audio, sony: sony, command: true)
        }
        #endif
        Divider()
        if sony.playback.supported {
            Group {
                Button(sony.playback.toggle.label) { sony.controlPlayback(sony.playback.toggle) }
                    .keyboardShortcut("p", modifiers: [.option, .command])
                Button("Previous Track") { sony.controlPlayback(.previous) }
                    .keyboardShortcut(.leftArrow, modifiers: [.option, .command])
                Button("Next Track") { sony.controlPlayback(.next) }
                    .keyboardShortcut(.rightArrow, modifiers: [.option, .command])
            }
            .disabled(sony.pending || !sony.playback.enabled)
        }
        if sony.multipoint.available { SwitchSourceButton(sony: sony).keyboardShortcut("3") }
        if sony.playback.supported {
            Menu("Playback Options") { PlaybackOptions(sony: sony, switching: switching) }
            Divider()
        }
        Button("Volume Up") { adjust(0.05) }.disabled((audio.volume ?? 1) >= 1)
        Button("Volume Down") { adjust(-0.05) }.disabled((audio.volume ?? 0) <= 0)
        if let mic = audio.microphone {
            Button(mic.muted ? "Unmute Headset Microphone on Mac" : "Mute Headset Microphone on Mac") {
                audio.toggleMute(mic)
            }.disabled(audio.checkingMute)
        }
        if sony.settings.mode != nil {
            Menu("Noise Control") {
                ForEach(ANCMode.allCases, id: \.self) { mode in
                    Button(mode.rawValue, systemImage: sony.settings.mode == mode ? "checkmark" : mode.symbol) {
                        sony.setMode(mode)
                    }
                }
            }
            .disabled(sony.pending || sony.settings.mode == nil)
        }
        if sony.settings.preset != nil && !sony.settings.presets.isEmpty {
            Menu("Equalizer") {
                ForEach(sony.settings.presets) { option in
                    Button(option.name, systemImage: option.id == sony.settings.preset ? "checkmark" : "waveform") {
                        sony.setPreset(option.id)
                    }
                }
            }
            .disabled(sony.pending || sony.settings.presets.isEmpty || sony.settings.preset == nil)
        }
        Divider()
        Button("Bluetooth Settings…", action: Navigation.bluetoothSettings)
        Button("Sound Settings…", action: Navigation.soundSettings)
    }
}
