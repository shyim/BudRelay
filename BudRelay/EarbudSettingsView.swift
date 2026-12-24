import SwiftUI
import CoreBluetooth
import UniformTypeIdentifiers

struct EarbudSettingsView: View {
    @ObservedObject var audio: DeviceManager
    @ObservedObject var scanner: FastPairManager
    @ObservedObject var sony: SonyControls
    @ObservedObject var profiles: AdaptiveProfiles
    @State private var pane = Pane.general
    @State private var timedOut = false
    @State private var refresh = 0

    private enum Pane: String, CaseIterable {
        case general = "General", power = "Power", profiles = "Profiles"
        case touch = "Touch Controls", voice = "Voice", calls = "Calls"
    }

    private var target: BluetoothOutput? {
        guard !audio.ldacActive, scanner.bluetoothState == .poweredOn,
              let output = audio.output, output.hasSonyService else { return nil }
        return output
    }

    private var hasContent: Bool {
        let state = sony.earbuds
        switch pane {
        case .general: return sony.multipoint.enabled != nil || state.priority != nil || state.singleEarbud != nil || state.powerOff != nil || sony.playback.autoPause != nil
        case .power: return state.batteryCare != nil || state.autoPowerSave != nil
        case .profiles: return !sony.profileFunctions.isEmpty
        case .touch: return state.touch.active(0) != nil
        case .voice: return state.guidance != nil
        case .calls: return state.headGestures != nil || state.sidetone != nil || state.microphoneGesture != nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let target {
                Picker("Earbud settings", selection: $pane) {
                    ForEach(Pane.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 22).padding(.top, 14)
                if target == sony.output && hasContent {
                    Form {
                        switch pane {
                        case .general: GeneralEarbudSettings(sony: sony, output: target)
                        case .power: PowerSettings(sony: sony, output: target)
                        case .profiles: SoundProfileSettings(sony: sony, profiles: profiles, output: target)
                        case .touch: TouchSettings(sony: sony, output: target)
                        case .voice: VoiceSettings(sony: sony, output: target)
                        case .calls: CallSettings(sony: sony, output: target)
                        }
                    }
                    .formStyle(.grouped).toggleStyle(.switch)
                    .scrollBounceBehavior(.basedOnSize)
                    .id(target.uid)
                    .disabled(sony.pending || sony.playback.inCall || profiles.applying)
                } else if sony.reconnecting {
                    ProgressView("Reconnecting earbud controls…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if timedOut || sony.error != nil {
                    ContentUnavailableView("Settings Unavailable", systemImage: "earbuds",
                        description: Text("Refresh to read the settings your earbuds support."))
                } else {
                    ProgressView("Reading earbud settings…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if let message = sony.error ?? sony.earbudError ?? (pane == .general ? sony.sourceError ?? sony.playbackError : nil) {
                    HStack {
                        Text(message).font(.callout)
                        Spacer()
                        Button("Retry", action: reload).disabled(sony.pending)
                    }.padding()
                } else if sony.playback.inCall {
                    Text("Finish the call to change earbud settings.").foregroundStyle(.secondary).padding()
                }
            } else {
                ContentUnavailableView("Connect Your Earbuds", systemImage: "earbuds",
                    description: Text(audio.ldacActive ? "Turn off LDAC to change earbud settings." :
                        "Select compatible Sony earbuds as your Mac’s sound output."))
            }
        }
        .frame(minWidth: 536, minHeight: 482)
        .navigationSubtitle(target?.displayName ?? "")
        .toolbar {
            if sony.pending { ProgressView().controlSize(.small) }
            Button("Refresh", systemImage: "arrow.clockwise", action: reload)
                .help("Refresh Earbud Settings").disabled(target == nil || sony.pending || profiles.applying)
        }
        .sonyControls(sony, for: .earbuds, output: target, bluetooth: scanner.bluetoothState)
        .onChange(of: target) { refresh += 1 }
        .task(id: refresh) {
            timedOut = false
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            timedOut = true
        }
    }

    private func reload() {
        guard let target, !sony.pending else { return }
        refresh += 1
        if sony.output == target { sony.refreshEarbuds() } else { sony.connect(to: target) }
    }
}

private struct GeneralEarbudSettings: View {
    @ObservedObject var sony: SonyControls
    let output: BluetoothOutput
    @State private var priority: UInt8?
    @State private var proposal: MultipointChange?

    var body: some View {
        let state = sony.earbuds
        if state.priority != nil || sony.multipoint.enabled != nil {
            Section {
                if let enabled = sony.multipoint.enabled {
                    Toggle("Multipoint", isOn: Binding(get: { enabled }, set: {
                        proposal = MultipointChange(output: output, enabled: $0)
                    }))
                    .disabled(!sony.canReconnect)
                    .confirmMultipoint($proposal, sony: sony)
                }
                if let current = state.priority {
                    Picker("Connection Priority", selection: Binding(get: { current }, set: {
                        if $0 != current { priority = $0 }
                    })) {
                        ForEach(state.priorities, id: \.self) { id in
                            Text(EarbudSettings.priorities[id] ?? "").tag(id)
                        }
                    }.disabled(!sony.canChangePriority)
                }
                if let codec = sony.settings.sound.codec {
                    LabeledContent("Current Codec", value: codec)
                }
            } header: {
                Text("Bluetooth")
            } footer: {
                if !sony.canReconnect {
                    Text("Pause playback to change Bluetooth settings.")
                } else if state.priority == nil {
                    Text("Multipoint lets your earbuds connect to two devices at once.")
                } else if !state.priorityEnabled {
                    Text("The earbuds have disabled connection priority changes.")
                } else {
                    Text("Choose Sound Quality for LDAC. Changing priority may briefly disconnect your earbuds.")
                }
            }
            .alert("Change connection priority?", isPresented: Binding(get: { priority != nil },
                    set: { if !$0 { priority = nil } }), presenting: priority) { value in
                Button("Change Priority") { sony.applyEarbud(.priority(value), to: output) }
                Button("Cancel", role: .cancel) {}
            } message: { value in
                Text("Choosing \(EarbudSettings.priorities[value] ?? "this mode") may disconnect your earbuds briefly. Audio could move to the speakers.")
            }
        }
        Section {
            if let single = state.singleEarbud {
                Toggle("Noise Control with One Earbud", isOn: Binding(get: { single }, set: {
                    sony.applyEarbud(.singleEarbud($0), to: output)
                }))
            }
            if let pause = sony.playback.autoPause {
                Toggle("Pause When Removed", isOn: Binding(get: { pause }, set: {
                    if sony.output == output { sony.setAutoPause($0) }
                }))
            }
            if let power = state.powerOff {
                Picker("Auto Power Off", selection: Binding(get: { power }, set: {
                    sony.applyEarbud(.powerOff($0), to: output)
                })) {
                    ForEach(state.powerOptions, id: \.self) { id in
                        Text(EarbudSettings.powerOptions[id] ?? "").tag(id)
                    }
                }
            }
        } header: {
            Text("Wear Detection")
        } footer: {
            if state.powerOff == 0x10 {
                Text("Your earbuds turn off after about 15 minutes out of your ears.")
            }
        }
    }
}

private struct VoiceSettings: View {
    @ObservedObject var sony: SonyControls
    let output: BluetoothOutput

    private static let languages: [UInt8: String] = [
        1: "English", 2: "French", 3: "German", 4: "Spanish", 5: "Italian", 6: "Portuguese",
        7: "Dutch", 8: "Swedish", 9: "Finnish", 10: "Russian", 11: "Japanese",
        13: "Brazilian Portuguese", 15: "Korean", 16: "Turkish", 0xf0: "Chinese"
    ]

    var body: some View {
        let state = sony.earbuds
        if let enabled = state.guidance {
            Section {
                Toggle("Voice Guidance", isOn: Binding(get: { enabled }, set: {
                    sony.applyEarbud(.guidance($0), to: output)
                })).disabled(!state.canToggleGuidance)
                if let volume = state.guidanceVolume {
                    Picker("Guidance Volume", selection: Binding(get: { volume }, set: {
                        sony.applyEarbud(.guidanceVolume($0), to: output)
                    })) {
                        ForEach(-2...2, id: \.self) { level in
                            Text(["Lowest", "Low", "Normal", "High", "Highest"][level + 2]).tag(Int8(level))
                        }
                    }.disabled(!enabled)
                }
                if let language = state.language.flatMap({ Self.languages[$0] }) {
                    LabeledContent("Language", value: language)
                }
            } footer: {
                Text("Use Sony Sound Connect to install a different voice language.")
            }
        }
    }
}

private struct CallSettings: View {
    @ObservedObject var sony: SonyControls
    let output: BluetoothOutput

    var body: some View {
        let state = sony.earbuds
        if let gesture = state.microphoneGesture, let tone = state.muteTone {
            Section {
                Toggle("Mute with Touch Controls", isOn: Binding(get: { gesture }, set: {
                    sony.applyEarbud(.microphoneGesture($0), to: output)
                }))
                Toggle("Microphone Off Tone", isOn: Binding(get: { tone }, set: {
                    sony.applyEarbud(.muteTone($0), to: output)
                })).disabled(!gesture)
            } header: {
                Text("Microphone")
            } footer: {
                Text("When enabled, the earbud gesture mutes or unmutes the microphone. Use your phone or calling app to end the call.")
            }
        }
        if state.headGestures != nil || state.sidetone != nil {
            Section("Calls") {
                if let enabled = state.headGestures {
                    Toggle(isOn: Binding(get: { enabled }, set: {
                        sony.applyEarbud(.headGestures($0), to: output)
                    })) {
                        Text("Head Gestures")
                        Text("Nod to answer or shake your head to decline a call.")
                    }
                    .accessibilityLabel("Head Gestures")
                    .accessibilityHint("Nod to answer or shake your head to decline a call.")
                }
                if let enabled = state.sidetone {
                    Toggle(isOn: Binding(get: { enabled }, set: {
                        sony.applyEarbud(.sidetone($0), to: output)
                    })) {
                        Text("Sidetone")
                        Text("Hear your own voice through the earbuds during calls.")
                    }
                    .accessibilityLabel("Sidetone")
                    .accessibilityHint("Hear your own voice through the earbuds during calls.")
                }
            }
        }
    }
}

private struct TouchSettings: View {
    @ObservedObject var sony: SonyControls
    let output: BluetoothOutput
    @State private var side = 0
    @State private var editingNames = false
    @State private var draft = [String: String]()
    @State private var labels = [String: String]()
    private var nameKey: String { "quickNames." + DeviceHistory.identifier(output.uid) }

    private var serviceIDs: [UInt8] {
        let access = sony.earbuds.quickAccess
        return Set((access.selection(1)?.slot.choices ?? []) + (access.selection(2)?.slot.choices ?? [])).sorted()
    }

    private func serviceTitle(_ id: UInt8, initial: UInt8) -> String {
        let name = labels[String(id)].map { "\($0) · \(id)" } ?? "Service \(id)"
        return id == initial ? name + " (Default)" : name
    }

    private var nameEditor: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Quick Access Names").font(.title2.bold())
            Text("These labels stay on this Mac. Clear a field to restore its numeric label.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                ForEach(serviceIDs, id: \.self) { id in
                    TextField("Service \(id)", text: Binding(
                        get: { draft[String(id)] ?? "" },
                        set: { draft[String(id)] = String($0.prefix(32)) }
                    ))
                }
            }.formStyle(.grouped).frame(height: min(270, 48 + CGFloat(serviceIDs.count) * 44))
            HStack {
                Spacer()
                Button("Cancel") { editingNames = false }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    labels = draft.compactMapValues {
                        let text = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                        return text.isEmpty ? nil : text
                    }
                    UserDefaults.standard.set(labels, forKey: nameKey)
                    editingNames = false
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 386)
    }

    private static let names: [UInt8: String] = [
        0x35: "Noise Control & Quick Access", 0x20: "Playback", 0x71: "Custom", 0x72: "Custom", 0xff: "Unassigned"
    ]
    private static let gestures: [UInt8: String] = [
        0: "Single Tap", 1: "Double Tap", 2: "Triple Tap", 3: "Repeated Taps", 0x22: "Touch and Hold"
    ]
    private static let functions: [UInt8: String] = [
        0: "None", 1: "Noise Cancellation, Transparency, Off", 2: "Noise Cancellation & Transparency",
        3: "Noise Cancellation & Off", 4: "Transparency & Off", 0x10: "Quick Attention",
        0x20: "Play or Pause", 0x21: "Next Track", 0x22: "Previous Track", 0x23: "Volume Up",
        0x24: "Volume Down", 0x3a: "Next Track", 0x3b: "Previous Track", 0x43: "Quick Access 1", 0x44: "Quick Access 2"
    ]

    var body: some View {
        let touch = sony.earbuds.touch
        if let preset = touch.active(side) {
            Section {
                Picker("Earbud", selection: $side) {
                    Text("Left").tag(0)
                    Text("Right").tag(1)
                }.pickerStyle(.segmented)
                Picker("Preset", selection: Binding(get: { preset.id }, set: {
                    sony.applyEarbud(.preset(side: side, value: $0), to: output)
                })) {
                    ForEach(touch.presets[side]) { option in
                        Text(Self.names[option.id] ?? "Other").tag(option.id)
                    }
                }.disabled(!touch.enabled[side])
            } footer: {
                if !touch.enabled[side] {
                    Text("The earbuds have disabled changes to this touch sensor.")
                }
            }

            if preset.id == 0xff {
                Text("No actions are assigned to this touch sensor.").foregroundStyle(.secondary)
            } else {
                Section {
                    ForEach(preset.gestures) { gesture in
                        let title = Self.gestures[gesture.id] ?? "Gesture"
                        if let value = touch.function(for: gesture, in: preset.id) {
                            if preset.id == 0x35, [0x43, 0x44].contains(value),
                               let service = sony.earbuds.quickAccess.selection(gesture.id) {
                                Picker(title, selection: Binding(get: { service.value }, set: {
                                    sony.applyEarbud(.quickAccess(side: side, action: gesture.id, service: $0), to: output)
                                })) {
                                    ForEach(service.slot.choices, id: \.self) { id in
                                        Text(serviceTitle(id, initial: service.slot.initial)).tag(id)
                                    }
                                }
                                .disabled(service.slot.choices.count < 2)
                                .accessibilityHint("Quick Access service")
                            } else if gesture.choices.isEmpty {
                                let function = Self.functions[value] ?? "Other"
                                HStack {
                                    Text(title)
                                    Spacer()
                                    Text(function).foregroundStyle(.secondary)
                                }
                                .accessibilityElement(children: .contain)
                            } else {
                                Picker(title, selection: Binding(get: { value }, set: {
                                    sony.applyEarbud(.gesture(side: side, preset: preset.id, action: gesture.id, value: $0),
                                                     to: output)
                                })) {
                                    ForEach(gesture.choices, id: \.self) { choice in
                                        Text(Self.functions[choice] ?? "Other").tag(choice)
                                    }
                                }
                            }
                        } else {
                            LabeledContent(title, value: "Unavailable")
                        }
                    }
                    if preset.id == 0x35, !serviceIDs.isEmpty {
                        HStack {
                            Button("Swap Taps") { sony.applyEarbud(.quickLayout(side: side, layout: .swap), to: output) }
                                .disabled(sony.earbuds.write(.quickLayout(side: side, layout: .swap)) == nil)
                            Button("Reset Taps") { sony.applyEarbud(.quickLayout(side: side, layout: .reset), to: output) }
                                .disabled(sony.earbuds.write(.quickLayout(side: side, layout: .reset)) == nil)
                            Spacer()
                            Button("Name Services…") { draft = labels; editingNames = true }
                        }
                        .onAppear { labels = UserDefaults.standard.dictionary(forKey: nameKey) as? [String: String] ?? [:] }
                        .sheet(isPresented: $editingNames) { nameEditor }
                    }
                } header: {
                    Text("Gestures")
                } footer: {
                    if preset.id == 0x35 && sony.earbuds.quickAccess.selection(1) != nil {
                        Text("Double and triple taps share Quick Access across both sides. Link services in Sony Sound Connect, then refresh.")
                    } else if preset.id == 0x35 && touch.selection.first == touch.selection.last {
                        Text("Both earbuds use this preset. Changing its single tap affects both sides.")
                    } else if preset.id == 0x35 || preset.id == 0x20 {
                        Text("Choose Custom to change what each tap or long press does.")
                    }
                }
                .disabled(!touch.enabled[side])
            }
        }
    }
}

private struct PowerSettings: View {
    @ObservedObject var sony: SonyControls
    let output: BluetoothOutput

    var body: some View {
        let power = sony.earbuds
        Section {
            LabeledContent("Battery Levels") { BatteryStrip(batteries: sony.settings.batteries) }
        }
        if let care = power.batteryCare, let limit = power.chargeLimit {
            Section {
                Toggle("Battery Care", isOn: Binding(get: { care }, set: {
                    sony.applyEarbud(.batteryCare($0), to: output)
                })).disabled(!power.careAvailable)
                LabeledContent("Charge Target", value: "\(limit)%")
            } footer: {
                Text(power.careAvailable ? "Limit charging to help extend the lifespan of the earbud batteries." :
                    "The earbuds can’t change Battery Care right now.")
            }
        }
        if let save = power.autoPowerSave, let threshold = power.savingThreshold {
            Section {
                Toggle("Auto Power Save", isOn: Binding(get: { save }, set: {
                    sony.applyEarbud(.autoPowerSave($0), to: output)
                }))
                LabeledContent("Battery Threshold", value: "\(threshold)%")
                if let active = power.savingActive {
                    HStack {
                        Text("Power Saving")
                        Spacer()
                        Text(active ? "Active" : "Inactive").foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .contain)
                }
            } footer: {
                Text("At low battery, the earbuds can temporarily limit effects such as EQ, DSEE and Speak-to-Chat.")
            }
        }
    }
}

private struct SoundProfileSettings: View {
    @ObservedObject var sony: SonyControls
    @ObservedObject var profiles: AdaptiveProfiles
    let output: BluetoothOutput
    @State private var context = SoundContext.mac
    @State private var choosingApp = false
    @State private var appError: String?

    private var deviceChoices: [SoundContext] {
        var options = Set(profiles.preferences.profiles.keys.filter(\.isDevice))
        if context.isDevice { options.insert(context) }
        if let local = SonySource.localAddress {
            for peer in sony.multipoint.paired where peer.id.uppercased() != local {
                options.insert(.paired(peer.id))
            }
        }
        return options.sorted { $0.rawValue < $1.rawValue }
    }

    private var appChoices: [SoundContext] {
        var ids = profiles.preferences.apps
        if let id = context.appID, !ids.contains(id) { ids.append(id) }
        return ids.map(SoundContext.app).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func addApp(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty else {
                appError = "Couldn’t identify the selected app."
                return
            }
            context = .app(id)
        } catch {
            appError = error.localizedDescription
        }
    }

    private func selection<Value>(_ path: WritableKeyPath<SoundProfile, Value>) -> Binding<Value> {
        let selected = context
        return Binding(get: { profiles.preferences[selected][keyPath: path] }, set: { value in
            var profile = profiles.preferences[selected]
            profile[keyPath: path] = value
            profiles.set(profile, for: selected, on: output)
        })
    }

    var body: some View {
        let preferences = profiles.preferences
        let current = preferences.enabled ? profiles.active :
            SoundContext.detect(sony.playback, sources: sony.multipoint, localID: SonySource.localAddress, profiles: preferences)
        Section {
            Toggle("Adaptive Sound Profiles", isOn: Binding(
                get: { preferences.enabled }, set: { profiles.setEnabled($0, on: output) }
            )).disabled(preferences.profiles.isEmpty)
            LabeledContent("Current Activity", value: current?.title(in: sony.multipoint) ?? "Unavailable").lineLimit(1)
        } footer: {
            if preferences.profiles.isEmpty {
                Text("Choose a setting below to create your first profile. Changes are saved on this Mac.")
            } else {
                Text("App rules override This Mac. A named device overrides Other Device. Changes take effect on the next activity.")
            }
        }
        Section {
            Picker("Profile", selection: $context) {
                ForEach(SoundContext.activities, id: \.self) { activity in Text(activity.title).tag(activity) }
                if !deviceChoices.isEmpty {
                    Section("Paired Devices") {
                        ForEach(deviceChoices, id: \.self) { peer in
                            Text(peer.title(in: sony.multipoint)).tag(peer)
                        }
                    }
                }
                if !appChoices.isEmpty {
                    Divider()
                    ForEach(appChoices, id: \.self) { app in Text(app.title).tag(app) }
                }
            }
            .help(context.appID ?? context.title(in: sony.multipoint))
            if sony.profileFunctions.contains(8) {
                Picker("Noise Control", selection: selection(\.mode)) {
                    Text("Keep Current").tag(ANCMode?.none)
                    ForEach(ANCMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(Optional(mode)) }
                }
            }
            if sony.profileFunctions.contains(0x10) {
                Picker("Equalizer", selection: selection(\.preset)) {
                    Text("Keep Current").tag(UInt8?.none)
                    ForEach(sony.settings.presets) { option in Text(option.name).tag(Optional(option.id)) }
                    if let id = preferences[context].preset, !sony.settings.presets.contains(where: { $0.id == id }) {
                        Text("Unavailable").tag(Optional(id))
                    }
                }
            }
            if sony.profileFunctions.contains(0x20) {
                Picker("Speak-to-Chat", selection: selection(\.chat)) {
                    Text("Keep Current").tag(Bool?.none)
                    Text("On").tag(Optional(true))
                    Text("Off").tag(Optional(false))
                }
            }
            HStack {
                Button("Add App…", systemImage: "plus") { appError = nil; choosingApp = true }
                Button(context.appID == nil ? "Reset Profile" : "Remove App") {
                    profiles.set(SoundProfile(), for: context, on: output)
                    if context.appID != nil || context.isDevice { context = .mac }
                }.disabled(context.appID == nil && preferences[context].isEmpty)
                Spacer()
                Button("Apply Now") { profiles.applyNow(context, on: output) }
                    .disabled(preferences[context].isEmpty)
            }
        } footer: {
            if let appError {
                Text(appError)
            } else if context.appID != nil && preferences[context].isEmpty {
                Text("Choose a setting to save this app’s profile.")
            } else if let message = profiles.message {
                Text(message)
            } else {
                Text("Apply Now changes sound immediately without switching devices or starting playback.")
            }
        }
        .fileImporter(isPresented: $choosingApp, allowedContentTypes: [.applicationBundle], onCompletion: addApp)
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
        .fileDialogConfirmationLabel("Add")
        .fileDialogMessage("Choose an app to customize how it sounds on these earbuds.")
        .onChange(of: context) { appError = nil }
    }
}
