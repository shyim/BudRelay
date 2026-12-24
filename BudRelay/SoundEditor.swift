import SwiftUI
import CoreBluetooth

struct SoundEditor: View {
    @ObservedObject var audio: DeviceManager
    @ObservedObject var scanner: FastPairManager
    @ObservedObject var sony: SonyControls

    private var target: BluetoothOutput? {
        scanner.bluetoothState == .poweredOn && audio.output?.hasSonyService == true ? audio.output : nil
    }

    var body: some View {
        Group {
            if let target {
                VStack(alignment: .leading, spacing: 16) {
                    if sony.output == target, sony.extendedControls, sony.settings.mode != nil || sony.settings.preset != nil {
                        SoundSettingsContent(sony: sony, output: target)
                            .id(target.uid)
                            .disabled(sony.pending || sony.playback.inCall)
                    } else if sony.capabilities != nil && !sony.extendedControls {
                        Text("Advanced sound settings are unavailable on this device.")
                    } else if sony.error == nil {
                        ProgressView(sony.reconnecting ? "Reconnecting earbud controls…" : "Reading sound settings…").frame(maxWidth: .infinity, minHeight: 220)
                    }
                    if let error = sony.error {
                        HStack {
                            Text(error).foregroundStyle(.secondary)
                            Spacer()
                            Button("Retry") { sony.connect(to: target) }
                        }
                    } else if sony.playback.inCall {
                        Text("Finish the call to change sound settings.").foregroundStyle(.secondary)
                    }
                }
            } else {
                ContentUnavailableView("Connect Your Earbuds", systemImage: "earbuds",
                    description: Text("Select compatible Sony earbuds as your Mac’s sound output."))
                    .frame(height: 220)
            }
        }
        .padding(22)
        .frame(width: 572)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
        .sonyControls(sony, for: .sound, output: target, bluetooth: scanner.bluetoothState)
    }
}

private struct SoundSettingsContent: View {
    @ObservedObject var sony: SonyControls
    let output: BluetoothOutput

    private var settings: SonySettings { sony.settings }
    private var sound: SoundTuning { settings.sound }

    private func apply(_ edit: SoundChange) { sony.applySound(edit, to: output) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(output.name).font(.title2.bold())
                Spacer()
                if sony.pending { ProgressView().controlSize(.small) }
                if let codec = sound.codec {
                    Label(codec, systemImage: "waveform").font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                        .help("Bluetooth codec reported by the earbuds")
                        .accessibilityLabel("Bluetooth codec, \(codec)")
                }
            }
            if let preset = settings.preset {
                EqualizerEditor(sony: sony, output: output, preset: preset)
            }
            if let level = settings.ambientLevel, let voice = settings.voiceFocus,
               let range = voice ? sound.voiceRange : sound.ambientRange, range.contains(level) {
                Divider()
                TransparencyEditor(level: level, voice: voice, range: range,
                                   supportsVoice: sound.voiceRange != nil,
                                   active: settings.mode == .transparency, apply: apply)
            }
            if let enabled = sound.chatEnabled {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    feature("Speak-to-Chat",
                            detail: sound.chatting ? "Conversation detected" : "Lower music and let voices through when you speak.",
                            enabled: enabled) { apply(.chat($0)) }
                    if let sensitivity = sound.sensitivity, let duration = sound.duration, sound.durations.count == 3 {
                        HStack(spacing: 20) {
                            Picker("Sensitivity", selection: Binding(get: { sensitivity }, set: {
                                apply(.chatOptions(sensitivity: $0, duration: duration))
                            })) {
                                Text("Auto").tag(UInt8(0))
                                Text("High").tag(UInt8(1))
                                Text("Low").tag(UInt8(2))
                            }
                            Picker("End after", selection: Binding(get: { duration }, set: {
                                apply(.chatOptions(sensitivity: sensitivity, duration: $0))
                            })) {
                                ForEach(sound.durations.indices, id: \.self) { i in
                                    Text("\(sound.durations[i]) seconds").tag(UInt8(i))
                                }
                                Text("Manually").tag(UInt8(3))
                            }
                        }
                        .disabled(!enabled)
                    }
                }
                .disabled(!sound.chatAvailable)
            }
            if sound.isExtreme, let auto = sound.dseeAuto {
                Divider()
                feature("DSEE Extreme", detail: dseeDescription(auto: auto), enabled: auto) { apply(.dsee($0)) }
                .disabled(!sound.dseeAvailable)
            }
        }
        .toggleStyle(.switch)
    }

    private func feature(_ name: String, detail: String, enabled: Bool, change: @escaping (Bool) -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
            Spacer()
            Toggle(name, isOn: Binding(get: { enabled }, set: change))
                .labelsHidden()
                .accessibilityLabel(name)
                .accessibilityHint(detail)
        }
    }

    private func dseeDescription(auto: Bool) -> String {
        if !sound.dseeAvailable { return "Unavailable with the current audio settings." }
        if !auto { return "Automatically restore detail in compressed audio." }
        switch sound.dseeActive {
        case true: return "Auto · Active"
        case false: return "Auto · Inactive"
        case nil: return "Auto"
        }
    }
}

private struct TransparencyEditor: View {
    let level: Int
    let voice: Bool
    let range: ClosedRange<Int>
    let supportsVoice: Bool
    let active: Bool
    let apply: (SoundChange) -> Void
    @State private var draft: Int?
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Transparency").font(.headline)
                Text(active ? "Active" : "Inactive").font(.callout).foregroundStyle(.secondary)
                Spacer()
                if supportsVoice {
                    Toggle("Voice Focus", isOn: Binding(get: { voice }, set: {
                        apply(.transparency(level: level, voice: $0))
                    }))
                    .help("Emphasize voices and announcements over surrounding noise")
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "ear").foregroundStyle(.secondary).accessibilityHidden(true)
                Slider(value: Binding(get: { Double(draft ?? level) }, set: { draft = Int($0.rounded()) }),
                       in: Double(range.lowerBound)...Double(range.upperBound), step: 1,
                       onEditingChanged: { editing = $0 }) {
                    Text("Transparency level")
                }
                .labelsHidden()
                Text("\(draft ?? level) / \(range.upperBound)").monospacedDigit().frame(minWidth: 54, alignment: .trailing)
            }
            // Keep drags local. Keyboard and accessibility changes can arrive
            // without an editing gesture, so coalesce those here as well.
            .task(id: editing ? nil : draft) {
                guard !editing, let value = draft else { return }
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled, !editing, draft == value else { return }
                draft = nil
                apply(.transparency(level: value, voice: voice))
            }
        }
    }
}

private struct EqualizerEditor: View {
    @ObservedObject var sony: SonyControls
    let output: BluetoothOutput
    let preset: UInt8
    @State private var draft: [Int]?
    @State private var destination: EQPreset?
    @State private var submitted: SoundChange?

    private static let frequencies = [31, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    private var levels: [Int] { draft ?? sony.settings.equalizerBands }
    private var modified: Bool { draft != nil && draft != sony.settings.equalizerBands }
    private var slots: [EQPreset] { sony.settings.writablePresets }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Equalizer").font(.headline)
                Spacer()
                EqualizerPicker(preset: preset, sony: sony).disabled(modified)
            }
            if levels.count == 10 {
                HStack(spacing: 0) {
                    ForEach(Self.frequencies.indices, id: \.self) { i in
                        band(i)
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
                .disabled(slots.isEmpty)
                HStack {
                    Button("Flat") { draft = Array(repeating: 0, count: 10) }
                        .disabled(slots.isEmpty || levels.allSatisfy { $0 == 0 })
                    Button("Revert") { draft = nil }.disabled(!modified)
                    Spacer()
                    Text(modified ? "Unsaved changes" : "Adjustments range from −6 to +6")
                        .font(.callout).foregroundStyle(.secondary)
                    Menu("Save As…") {
                        ForEach(slots) { slot in
                            Button(slot.name) { destination = slot }
                        }
                    }
                    .fixedSize()
                    .disabled(!modified || slots.isEmpty)
                }
            } else {
                Text("The earbuds haven’t reported ten equalizer levels.").foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
        .alert("Replace \(destination?.name ?? "preset")?", isPresented: Binding(
            get: { destination != nil }, set: { if !$0 { destination = nil } }), presenting: destination) { slot in
            Button("Cancel", role: .cancel) {}
            Button("Save and Use", role: .destructive) {
                let change = SoundChange.equalizer(slot.id, levels)
                submitted = change
                sony.applySound(change, to: output)
            }
        } message: { slot in
            Text("This replaces all ten levels in \(slot.name) on your earbuds and activates that preset.")
        }
        .onChange(of: sony.pending) {
            guard !sony.pending, let submitted else { return }
            if sony.error == nil && submitted.matches(sony.settings) { draft = nil }
            self.submitted = nil
        }
    }

    private func band(_ i: Int) -> some View {
        let hz = Self.frequencies[i]
        let level = levels[i]
        return VStack(spacing: 6) {
            Text(level > 0 ? "+\(level)" : "\(level)")
                .font(.callout.weight(.medium)).monospacedDigit()
                .foregroundStyle(level == 0 ? Color.secondary : Color.sound)
            BandSlider(frequency: hz, value: Binding(get: {
                levels.indices.contains(i) ? levels[i] : 0
            }, set: { value in
                var updated = levels
                guard updated.indices.contains(i) else { return }
                updated[i] = value
                draft = updated == sony.settings.equalizerBands ? nil : updated
            }))
            .frame(width: 30, height: 126)
            Text(hz >= 1000 ? "\(hz / 1000)k" : "\(hz)").font(.callout).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .help("\(hz) Hz")
    }
}

// Native vertical sliders retain keyboard input, VoiceOver and tick snapping.
private struct BandSlider: NSViewRepresentable {
    let frequency: Int
    @Binding var value: Int

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

    func makeNSView(context: Context) -> NSSlider {
        let slider = NSSlider(value: Double(value), minValue: -6, maxValue: 6,
                              target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        slider.isVertical = true
        slider.numberOfTickMarks = 13
        slider.allowsTickMarkValuesOnly = true
        slider.isContinuous = true
        slider.setAccessibilityLabel("\(frequency) Hz")
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.value = $value
        slider.isEnabled = context.environment.isEnabled
        slider.integerValue = value
    }

    final class Coordinator: NSObject {
        var value: Binding<Int>
        init(value: Binding<Int>) { self.value = value }
        @objc func changed(_ sender: NSSlider) { value.wrappedValue = sender.integerValue }
    }
}
