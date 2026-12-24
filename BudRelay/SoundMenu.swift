import SwiftUI
import CoreBluetooth

struct SoundMenu: View {
    @EnvironmentObject private var connection: EarbudConnection
    @ObservedObject var audio: DeviceManager
    @ObservedObject var scanner: FastPairManager
    @ObservedObject var sony: SonyControls
    @ObservedObject var navigation: Navigation
    @EnvironmentObject private var history: DeviceHistory
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    #if BUDRELAY_LDAC
    @EnvironmentObject private var ldac: LDACSession
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            #if BUDRELAY_LDAC
            if ldac.running && audio.output == nil {
                LDACConnecting(audio: audio, sony: sony).padding(.horizontal, 8)
            } else {
                outputControls
            }
            LDACFailure()
            #else
            outputControls
            #endif
            Divider()
            HStack(spacing: 4) {
                Button("Audio Devices…") { showWindow(browse: true) }
                    .buttonStyle(SoundRowStyle())
                more
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 13)
        .padding(.bottom, 6)
        .frame(width: 304)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var outputControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            let saved = connection.destination != nil && !audio.ldacActive && audio.output?.canMonitor != true
            if saved {
                RememberedEarbuds(compact: true).padding(.horizontal, 8)
                if audio.output != nil { Divider() }
            }
            if let output = audio.output {
                if sony.output == output && sony.playback.supported {
                    PlaybackControls(sony: sony, compact: true)
                        .padding(.horizontal, 8)
                    Divider()
                }
                sound(output)
                Divider()
                device(output)
                #if BUDRELAY_LDAC
                if sony.canUseLDAC(on: output) || output.isLDAC {
                    LDACControl(audio: audio, sony: sony).padding(.horizontal, 8)
                }
                #endif
                if output.hasSonyService || sony.canFind(output) {
                    if sony.multipoint.available { MacSourceStatus() }
                    if sony.multipoint.available {
                        Divider()
                        ConnectedDevices(sony: sony)
                    }
                    Divider()
                    earbudControls(output)
                }
            } else if !saved {
                Label("No Bluetooth Audio", systemImage: "headphones")
                    .font(.headline).padding(.horizontal, 8)
                Text("Choose your headphones as the output in Sound Settings.")
                    .foregroundStyle(.secondary).padding(.horizontal, 8)
                Button("Sound Settings…") { dismiss(); Navigation.soundSettings() }
                    .buttonStyle(SoundRowStyle())
            }
        }
        .sonyControls(sony, for: .menu, output: audio.output, bluetooth: scanner.bluetoothState)
    }

    private func sound(_ output: BluetoothOutput) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(soundTitle).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                MicrophoneButton(audio: audio)
                if let value = audio.volume {
                    Text(value, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if audio.muteError { Text("Couldn’t confirm microphone mute. Check Sound Settings.").foregroundStyle(.red) }
            if let value = audio.volume {
                VolumeSlider(value: value, audio: audio, output: output)
                if audio.volumeError { Text("macOS couldn’t change the volume.").foregroundStyle(.red) }
            } else {
                Text("Use the volume controls on your device.").foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 3)
    }

    private var soundTitle: String {
        #if BUDRELAY_LDAC
        if audio.output?.isLDAC == true { return ldac.status.volumeTitle }
        #endif
        return sony.multipoint.activeSource?.isLocal == false ? "Mac Volume" : "Sound"
    }

    private func device(_ output: BluetoothOutput) -> some View {
        let status = BatteryStatus(live: sony.output == output ? sony.settings.batteries : Batteries(),
                                   previous: history.reports(for: output))
        return Button {
            showWindow(browse: false)
        } label: {
            HStack(spacing: 10) {
                if (sony.output == output && sony.showsEarbuds) || output.isLDAC {
                    EarbudPair(size: 22)
                } else {
                    Image(systemName: "headphones.circle.fill").font(.largeTitle)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(history.title(for: output)).fontWeight(.medium).lineLimit(2)
                        if sony.output == output, let codec = sony.settings.sound.codec {
                            Text(codec).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    if sony.output == output, let battery = sony.settings.headphoneBattery?.battery {
                        HeadphoneBatteryLabel(battery: battery)
                    } else if output.canMonitor && (sony.showsEarbuds || !status.previous.isEmpty) {
                        BatteryStrip(batteries: status.live, previous: status.previous).layoutPriority(1)
                    } else if !output.isLDAC {
                        Text("Active output").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(SoundRowStyle())
        .accessibilityLabel("Show Audio Controls for \(history.title(for: output))")
        .accessibilityValue(sony.output == output
            ? (output.isGenericHeadset && status.live.headphones == nil && status.previous.isEmpty
                ? "Active output" : status.description(at: .now)) : "Active output")
        .help("Show Audio Controls")
    }

    @ViewBuilder
    private func earbudControls(_ output: BluetoothOutput) -> some View {
        if scanner.bluetoothState == .unauthorized {
            Button("Allow Bluetooth Access…") { dismiss(); Navigation.bluetoothPrivacy() }
                .buttonStyle(SoundRowStyle())
        } else if scanner.bluetoothState != .poweredOn {
            Button("Bluetooth Settings…") { dismiss(); Navigation.bluetoothSettings() }
                .buttonStyle(SoundRowStyle())
        } else {
            if sony.canFind(output) {
                Button {
                    dismiss()
                    openWindow(id: "find")
                    NSApp.activate()
                } label: {
                    Label("Find My Earbuds…", systemImage: "dot.radiowaves.left.and.right")
                }
                .buttonStyle(SoundRowStyle())
            }
            if let current = sony.settings.mode {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Listening Mode").font(.headline).accessibilityAddTraits(.isHeader)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                    modeRow(.off, symbol: "power", current: current)
                    modeRow(.transparency, symbol: "person.wave.2.fill", current: current)
                    modeRow(.noiseCancellation, symbol: "person.and.background.dotted", current: current)
                }
                .disabled(sony.pending)
            }
            if let preset = sony.settings.preset, !sony.settings.presets.isEmpty {
                if sony.settings.mode != nil { Divider() }
                HStack {
                    Text("Equalizer").font(.headline)
                    Spacer()
                    EqualizerPicker(preset: preset, sony: sony)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
            }
            if sony.extendedControls && sony.hasSoundControls {
                Button {
                    dismiss()
                    openWindow(id: "sound")
                    NSApp.activate()
                } label: {
                    Label("Customize Sound…", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(SoundRowStyle())
            }
            if let error = sony.error {
                HStack {
                    Text(error).font(.callout)
                    Spacer()
                    Button("Retry") { sony.connect(to: output) }
                }
                .padding(8)
            } else if output.hasSonyService && sony.readingSound {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(sony.reconnecting ? "Reconnecting earbud controls…" : "Reading earbud settings…").foregroundStyle(.secondary)
                }
                .padding(8)
            }
        }
    }

    private func modeRow(_ mode: ANCMode, symbol: String, current: ANCMode) -> some View {
        let selected = current == mode
        return Button {
            if !selected { sony.setMode(mode) }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "checkmark").font(.body.weight(.semibold))
                    .frame(width: 14).opacity(selected ? 1 : 0)
                Image(systemName: symbol).frame(width: 18)
                Text(mode.rawValue)
            }
        }
        .buttonStyle(SoundRowStyle())
        .accessibilityLabel(mode.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("For single-earbud use, check Earbud Settings (⌘6).")
    }

    private var more: some View {
        Menu {
            Button("Show Audio Controls") { showWindow(browse: false) }.disabled(audio.output == nil && !audio.ldacActive)
            Button("Device Info…") {
                dismiss()
                openWindow(id: "info")
                NSApp.activate()
            }
            if audio.output?.canMonitor == true && !audio.ldacActive { ReconnectButton(selected: true) }
            if sony.extendedControls {
                Button("Earbud Settings…") {
                    dismiss()
                    openWindow(id: "earbuds")
                    NSApp.activate()
                }
            }
            Button(scanner.isScanning ? "Stop Scan" : "Scan for Devices") {
                if scanner.isScanning {
                    scanner.stopScanning()
                } else {
                    showWindow(browse: true)
                    scanner.startScanning()
                }
            }
            .disabled(scanner.bluetoothState != .poweredOn)
            Divider()
            Button("Bluetooth Settings…") { dismiss(); Navigation.bluetoothSettings() }
            Button("Sound Settings…") { dismiss(); Navigation.soundSettings() }
            Divider()
            Button("BudRelay Settings…") {
                dismiss()
                openSettings()
                NSApp.activate()
            }
            Button("Quit BudRelay") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More")
        .help("More")
    }

    private func showWindow(browse: Bool) {
        dismiss()
        navigation.showDevices(browse, using: openWindow)
    }
}

struct SoundRowStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .background(Color.primary.opacity(configuration.isPressed ? 0.16 : hovered ? 0.09 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
            .onHover { hovered = $0 }
    }
}
