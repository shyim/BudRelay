import SwiftUI
import CoreBluetooth

extension ANCMode {
    var symbol: String {
        switch self {
        case .off: "power"
        case .noiseCancellation: "waveform"
        case .transparency: "ear"
        }
    }
}

struct AudioView: View {
    let output: BluetoothOutput
    @EnvironmentObject private var audio: DeviceManager
    @EnvironmentObject private var history: DeviceHistory
    @EnvironmentObject private var sony: SonyControls
    @EnvironmentObject private var scanner: FastPairManager
    #if BUDRELAY_LDAC
    @EnvironmentObject private var ldac: LDACSession
    #endif
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 660
            let compact = !wide && proxy.size.height < 610
            let layout = wide ? AnyLayout(HStackLayout(spacing: 32)) : AnyLayout(VStackLayout(spacing: compact ? 18 : 28))
            ScrollView {
                layout {
                    identity(wide: wide, compact: compact)
                        .frame(width: wide ? min(300, proxy.size.width * 0.38) : nil)
                        .accessibilityElement(children: .contain)
                        .accessibilitySortPriority(1)
                    controls(compact: compact)
                        .frame(maxWidth: wide ? 416 : 450)
                        .accessibilityElement(children: .contain)
                }
                .padding(.horizontal, wide ? 32 : 18)
                .padding(.vertical, wide ? 14 : 18)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background {
                RadialGradient(colors: [Color.sound.opacity(0.085), .clear],
                               center: UnitPoint(x: wide ? 0.24 : 0.5, y: wide ? 0.53 : 0.24),
                               startRadius: 0, endRadius: wide ? 272 : 210)
                    .ignoresSafeArea()
            }
        }
    }

    private func identity(wide: Bool, compact: Bool) -> some View {
        let hasSources = sony.output == output && sony.multipoint.available
        let spacing: CGFloat = wide ? (hasSources ? 11 : 32) : (compact ? 10 : 18)
        return VStack(spacing: spacing) {
            VStack(spacing: 6) {
                Text(history.title(for: output))
                    .font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.7).help(history.title(for: output))
                    .textSelection(.enabled)
                HStack(spacing: 6) {
                    if sony.pending {
                        ProgressView().controlSize(.small)
                        Text("Checking setting…").foregroundStyle(Color.detail)
                    } else {
                        Circle().fill(Color.signal).frame(width: 7, height: 7)
                        Text("Mac Audio").font(.body.weight(.medium)).foregroundStyle(Color.signal)
                        if output.isLDAC {
                            Text("· LDAC").foregroundStyle(Color.detail)
                        } else if sony.output == output, let codec = sony.settings.sound.codec {
                            Text("· \(codec)").foregroundStyle(Color.detail)
                                .help("Bluetooth codec reported by the earbuds")
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if (sony.output == output && sony.showsEarbuds) || output.isLDAC {
                EarbudPair(batteries: sony.output == output ? sony.settings.batteries : Batteries(),
                           previous: history.reports(for: output), showCharge: !output.isLDAC,
                           size: wide && !hasSources ? 106 : (compact ? 69 : 86))
                #if BUDRELAY_LDAC
                if sony.canUseLDAC(on: output) {
                    LDACControl(audio: audio, sony: sony)
                        .padding(.horizontal, 8).frame(maxWidth: 450)
                }
                #endif
                if sony.multipoint.available { MacSourceStatus() }
                if hasSources {
                    VStack(spacing: 6) {
                        Divider()
                        ConnectedDevices(sony: sony)
                    }
                    .frame(maxWidth: 450)
                }
            } else {
                if sony.output == output, let battery = sony.settings.headphoneBattery?.battery {
                    HeadphoneBatteryLabel(battery: battery)
                }
                Image(systemName: output.name.localizedCaseInsensitiveContains("speaker") ? "hifispeaker.fill" : "headphones")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: wide ? 112 : 86))
                    .foregroundStyle(Color.sound)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func controls(compact: Bool) -> some View {
        let showPlayer = sony.output == output && sony.playback.supported
        return VStack(alignment: .leading, spacing: compact ? 13 : (showPlayer ? 15 : 22)) {
            if showPlayer { PlaybackControls(sony: sony) }
            volume
            Divider()
            if output.isLDAC {
                #if BUDRELAY_LDAC
                VStack(alignment: .leading, spacing: 6) {
                    LDACControl(audio: audio, sony: sony)
                    LDACLinkView(status: ldac.status)
                    Text("Turn off LDAC to reconnect your earbuds and use Sony controls.")
                        .font(.callout).foregroundStyle(Color.detail)
                }
                #endif
            } else if scanner.bluetoothState == .unauthorized {
                Text("Allow Bluetooth access to control noise and equalizer presets.")
                Button("Allow Bluetooth Access…", action: Navigation.bluetoothPrivacy)
            } else if scanner.bluetoothState == .poweredOff {
                Text("Turn on Bluetooth to control your earbuds.")
                Button("Bluetooth Settings…", action: Navigation.bluetoothSettings)
            } else if scanner.bluetoothState != .poweredOn {
                if CBManager.authorization == .notDetermined {
                    Text("Waiting for Bluetooth permission. Choose Allow in the macOS prompt to load earbud controls.")
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Waiting for Bluetooth…").foregroundStyle(Color.detail)
                }
                Button("Bluetooth Settings…", action: Navigation.bluetoothSettings)
            } else if !output.hasSonyService {
                HStack {
                    if output.isGenericHeadset {
                        Button("Device Info…") { openWindow(id: "info") }
                    }
                    Button("Sound Settings…", action: Navigation.soundSettings)
                }
            } else if sony.output == output || sony.error != nil {
                if let mode = sony.settings.mode {
                    NoiseChooser(mode: mode, select: sony.setMode)
                        .disabled(sony.pending)
                }
                if let preset = sony.settings.preset, !sony.settings.presets.isEmpty {
                    if sony.settings.mode != nil { Divider() }
                    equalizer(preset, compact: compact)
                }
                if let error = sony.error {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error).fixedSize(horizontal: false, vertical: true)
                        Button("Retry") { sony.connect(to: output) }
                    }
                } else if sony.readingSound {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(sony.reconnecting ? "Reconnecting earbud controls…" : "Reading earbud settings…").foregroundStyle(Color.detail)
                    }
                }
            }
        }
    }

    private var volume: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(volumeTitle).font(.title3.weight(.semibold))
                Spacer()
                MicrophoneButton(audio: audio)
                if let value = audio.volume {
                    Text(value, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().foregroundStyle(Color.detail)
                }
            }
            if audio.muteError { Text("Couldn’t confirm microphone mute. Check Sound Settings.").foregroundStyle(.red) }
            if let value = audio.volume {
                VolumeSlider(value: value, audio: audio, output: output)
                if audio.volumeError { Text("macOS couldn’t change the volume.").foregroundStyle(.red) }
            } else {
                Text("Use the volume controls on your device.").foregroundStyle(Color.detail)
            }
        }
    }

    private var volumeTitle: String {
        #if BUDRELAY_LDAC
        if output.isLDAC { return ldac.status.volumeTitle }
        #endif
        return sony.multipoint.activeSource?.isLocal == false ? "Mac Volume" : "Volume"
    }

    private func equalizer(_ preset: UInt8, compact: Bool) -> some View {
        VStack(spacing: compact ? 6 : 12) {
            HStack {
                Text("Equalizer").font(.title3.weight(.semibold))
                Spacer()
                EqualizerPicker(preset: preset, sony: sony)
                if sony.extendedControls {
                    Button("Customize Sound", systemImage: "slider.horizontal.3") { openWindow(id: "sound") }
                        .labelStyle(.iconOnly)
                        .help("Customize Sound (⌘4)")
                }
            }
            if !sony.settings.equalizerBands.isEmpty {
                EqualizerCurve(bands: sony.settings.equalizerBands, compact: compact)
            }
        }
    }
}

struct VolumeSlider: View {
    let value: Float
    @ObservedObject var audio: DeviceManager
    let output: BluetoothOutput

    var body: some View {
        Slider(value: Binding(get: { value }, set: { audio.setVolume($0, on: output) })) {
            Text("Volume")
        } minimumValueLabel: {
            Image(systemName: "speaker.fill")
        } maximumValueLabel: {
            Image(systemName: "speaker.wave.3.fill")
        }
        .labelsHidden().controlSize(.large)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("output.volume")
        .accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
    }
}

struct EqualizerPicker: View {
    let preset: UInt8
    @ObservedObject var sony: SonyControls

    var body: some View {
        Picker("Equalizer", selection: Binding(get: { preset }, set: sony.setPreset)) {
            if !sony.settings.presets.contains(where: { $0.id == preset }) {
                Text("Current Setting").tag(preset)
            }
            ForEach(sony.settings.presets) { option in Text(option.name).tag(option.id) }
        }
        .labelsHidden().fixedSize().disabled(sony.pending)
    }
}

private struct NoiseChooser: View {
    let mode: ANCMode
    let select: (ANCMode) -> Void
    @State private var hovered: ANCMode?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Noise Control").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 0) {
                ForEach(ANCMode.allCases, id: \.self) { choice in
                    let selected = mode == choice
                    Button {
                        if !selected { select(choice) }
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: choice.symbol)
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(selected ? Color(nsColor: .windowBackgroundColor) : Color.primary)
                                .frame(width: 48, height: 48)
                                .background(selected ? Color.sound : Color.primary.opacity(hovered == choice ? 0.14 : 0.075), in: Circle())
                                .overlay(alignment: .bottomTrailing) {
                                    if selected && differentiate {
                                        Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                                            .foregroundStyle(.background, .primary)
                                    }
                                }
                            Text(choice.rawValue).font(.callout.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Color.sound : Color.primary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(choice.rawValue)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help("For single-earbud use, check Earbud Settings (⌘6).")
                    .onHover { over in
                        if over { hovered = choice } else if hovered == choice { hovered = nil }
                    }
                }
            }
        }
    }
}

// A read-only plot of the ten levels the earbuds reported for this preset.
private struct EqualizerCurve: View {
    let bands: [Int]
    let compact: Bool

    var body: some View {
        VStack(spacing: 4) {
            Canvas { context, size in
                guard bands.count == 10 else { return }
                let mid = size.height / 2
                let points = bands.enumerated().map { i, level in
                    CGPoint(x: 4 + (size.width - 8) * CGFloat(i) / 9,
                            y: mid - CGFloat(level) * (mid - 4) / 6)
                }
                var guides = Path()
                for point in points {
                    guides.move(to: CGPoint(x: point.x, y: 0))
                    guides.addLine(to: CGPoint(x: point.x, y: size.height))
                }
                context.stroke(guides, with: .color(.primary.opacity(0.1)), lineWidth: 1)
                var curve = Path()
                curve.addLines(points)
                context.stroke(curve, with: .color(.sound), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                for point in points {
                    let rect = CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)
                    context.fill(Path(ellipseIn: rect), with: .color(.sound))
                }
            }
            .frame(height: compact ? 28 : 44)
            HStack {
                Text("31 Hz")
                Spacer()
                Text("16 kHz")
            }
            .font(.subheadline).monospacedDigit().foregroundStyle(Color.detail)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("Equalizer levels from bass to treble")
        .accessibilityValue(bands.map(String.init).joined(separator: ", "))
    }
}

struct MicrophoneButton: View {
    @ObservedObject var audio: DeviceManager

    var body: some View {
        if let mic = audio.microphone {
            let label = mic.muted ? "Unmute Headset Microphone on Mac" : "Mute Headset Microphone on Mac"
            Button(label, systemImage: mic.muted ? "mic.slash.fill" : "mic.fill") {
                audio.toggleMute(mic)
            }
            .disabled(audio.checkingMute)
            .buttonStyle(.borderless).labelStyle(.iconOnly)
            .foregroundStyle(mic.muted ? Color.orange : Color.secondary)
            .accessibilityValue(mic.muted ? "Muted" : "Unmuted")
            .help(label)
        }
    }
}

struct HeadphoneBatteryLabel: View {
    let battery: Battery
    var body: some View {
        Label(battery.level.map { "\($0)%" } ?? "Charging",
              systemImage: battery.charging ? "battery.100percent.bolt" : "battery.\(((battery.level ?? 0) + 12) / 25 * 25)percent")
            .monospacedDigit()
            .accessibilityLabel("Battery, \(battery.description)")
    }
}
