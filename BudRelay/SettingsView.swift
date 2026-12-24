import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers
import UserNotifications

enum SettingsPane: String {
    case general = "General"
    case battery = "Battery"
    case audio = "Audio"
    case switching = "Switching"
    case shortcuts = "Shortcuts"
}

struct SettingsView: View {
    @AppStorage("showNotifications") private var notifications = true
    @AppStorage("showMenuExtra") private var showMenuExtra = true
    @ObservedObject var switching: AutomaticSwitching
    @ObservedObject var shortcuts: GlobalShortcuts
    @AppStorage("settingsPane") private var pane = SettingsPane.general
    @StateObject private var login = LoginItem()
    @State private var permission: UNAuthorizationStatus = .notDetermined

    var body: some View {
        TabView(selection: $pane) {
            Tab("General", systemImage: "gearshape", value: SettingsPane.general) { general }
            Tab("Battery", systemImage: "battery.75percent", value: SettingsPane.battery) { BatterySettings() }
            #if BUDRELAY_LDAC
            Tab("Audio", systemImage: "waveform", value: SettingsPane.audio) {
                Form { LDACSettings() }.scrollBounceBehavior(.basedOnSize)
            }
            #endif
            Tab("Switching", systemImage: "arrow.left.arrow.right", value: SettingsPane.switching) {
                SwitchingSettings(switching: switching)
            }
            Tab("Shortcuts", systemImage: "keyboard", value: SettingsPane.shortcuts) {
                ShortcutSettings(shortcuts: shortcuts)
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .frame(width: 480, height: paneHeight)
        .navigationTitle(pane.rawValue)
        .task {
            #if !BUDRELAY_LDAC
            if pane == .audio { pane = .general }
            #endif
            login.refresh()
            await checkPermission()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login.refresh()
            Task { await checkPermission() }
        }
    }

    private var paneHeight: CGFloat {
        switch pane {
        case .general: return 340
        case .battery: return 596
        case .audio: return 620
        case .switching: return 620
        case .shortcuts: return 580
        }
    }

    private var general: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { login.registered }, set: login.setEnabled)) {
                    Label("Launch at login", systemImage: "power")
                }
                if login.status == .requiresApproval {
                    LabeledContent("Needs approval") {
                        Button("Open Login Items…", action: SMAppService.openSystemSettingsLoginItems)
                    }
                }
                if let error = login.error {
                    Label(error, systemImage: "exclamationmark.triangle").font(.callout)
                }
                Toggle(isOn: $showMenuExtra) {
                    Label("Show BudRelay in the menu bar", systemImage: "menubar.rectangle")
                }
                Toggle(isOn: Binding(get: { notifications && permission != .denied && permission != .notDetermined },
                                     set: setNotifications)) {
                    Label("Notify me about nearby devices", systemImage: "bell")
                }
                .disabled(permission == .denied)
                if permission == .denied {
                    Link("Open Notification Settings…", destination: URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                }
            }
            #if BUDRELAY_UPDATES
            UpdateSettings()
            #endif
        }
    }

    private func checkPermission() async {
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func setNotifications(_ enabled: Bool) {
        notifications = enabled
        guard enabled && permission == .notDetermined else { return }
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            await checkPermission()
        }
    }
}

private struct BatterySettings: View {
    @AppStorage("showConnectionPanel") private var connections = true
    @AppStorage(BatteryWidgetMessage.preference) private var widget = false
    @AppStorage("showMenuExtra") private var menu = true
    @AppStorage("menuBattery") private var percentage = false
    @AppStorage("lowBatteryAlerts") private var lowBattery = true
    @AppStorage("earbudWarningLevel") private var buds = 20
    @AppStorage("caseWarningLevel") private var chargingCase = 20
    @AppStorage("unevenDrainPoints") private var difference = 0
    @AppStorage("earbudChargeTarget") private var chargeTarget = 0

    var body: some View {
        Form {
            Section {
                Toggle("Show batteries on connection", isOn: $connections)
                Toggle("Show percentage in menu bar", isOn: $percentage).disabled(!menu)
            } footer: {
                Text(menu ? "Shows the headset level or the lower of two earbud levels. A bolt indicates charging." :
                    "Turn on the menu bar icon in General first.")
            }
            Section {
                Toggle("Low battery alerts", isOn: $lowBattery)
                Picker("Headphones and earbuds", selection: $buds) { percentages }.disabled(!lowBattery)
                Picker("Charging case", selection: $chargingCase) {
                    Text("Off").tag(0)
                    percentages
                }.disabled(!lowBattery)
                Picker("Uneven battery drain", selection: $difference) {
                    Text("Off").tag(0)
                    ForEach(BatteryPreferences.differences, id: \.self) { points in
                        Text("\(points) percentage points").tag(points)
                    }
                }
            } footer: {
                Text("Uneven drain compares how much each earbud uses over at least ten minutes of listening with both earbuds.")
            }
            Section {
                Picker("Notify when both earbuds reach", selection: $chargeTarget) {
                    Text("Off").tag(0)
                    ForEach(BatteryPreferences.targets, id: \.self) { level in Text("\(level)%").tag(level) }
                }
            } footer: {
                Text("Shows a silent alert after both levels are confirmed. This may happen when you take the earbuds out of the case.")
            }
            Section {
                Toggle("Enable battery widget", isOn: $widget)
            } footer: {
                Text("Add Earbud Batteries in Notification Center. When enabled, local apps can see charge levels, charging states and the reading time.")
            }
        }.scrollBounceBehavior(.basedOnSize)
    }

    private var percentages: some View {
        ForEach(BatteryPreferences.levels, id: \.self) { level in Text("\(level)%").tag(level) }
    }
}

private struct SwitchingSettings: View {
    @ObservedObject var switching: AutomaticSwitching
    @EnvironmentObject private var sony: SonyControls
    @State private var error: String?
    @AppStorage(EarbudConnection.preference) private var restoreAudio = true
    @EnvironmentObject private var connection: EarbudConnection
    @EnvironmentObject private var history: DeviceHistory
    @State private var choosingApps = false

    var body: some View {
        Form {
            Section {
                Toggle("Reconnect after wake or case opening", isOn: $restoreAudio)
                Toggle("Remember preferred headphones across restarts", isOn: Binding(
                    get: { connection.preferred.key != nil },
                    set: { connection.choosePreferred($0 ? history.key : nil) }))
                    .disabled(!restoreAudio || (history.key == nil && connection.preferred.key == nil))
                if restoreAudio, let key = connection.preferred.key {
                    LabeledContent("Preferred pair") {
                        if key != history.key, let current = history.key {
                            Button("Use Last Connected Pair") { connection.choosePreferred(current) }
                        } else if connection.preferred.suspended {
                            Button("Resume Reconnecting") { connection.choosePreferred(key) }
                        } else {
                            Text(history.profile.name.isEmpty ? (history.profile.model ?? "Last connected device") : history.profile.name)
                        }
                    }
                }
            } footer: {
                Text("BudRelay reconnects only when built-in audio is idle. Choosing another output pauses recovery.")
            }
            Section {
                Toggle("Switch to Mac audio automatically", isOn: Binding(
                    get: { switching.enabled }, set: switching.setEnabled))
                preferredPlayback
                Toggle("Switch back when Mac audio stops", isOn: Binding(
                    get: { switching.returnWhenIdle }, set: switching.setReturnWhenIdle))
                    .disabled(!switching.enabled)
                if switching.enabled && switching.returnWhenIdle {
                    Picker("Switch back after", selection: Binding(
                        get: { switching.returnDelay }, set: switching.setReturnDelay)) {
                        ForEach(AutomaticSwitching.delays, id: \.self) { seconds in
                            Text("\(seconds) seconds").tag(seconds)
                        }
                    }
                }
                if let until = switching.pausedUntil {
                    LabeledContent("Paused until \(until, style: .time)") {
                        Button("Resume", action: switching.resume)
                    }
                } else if let until = switching.stayUntil {
                    LabeledContent("Staying on this Mac until \(until, style: .time)") {
                        Button("End Early", action: switching.endStay)
                    }
                }
            } header: {
                Text("Multipoint")
            } footer: {
                Text("When both devices connect, BudRelay selects your preference if both are idle. New Mac playback can take over from an idle device. Calls and microphone use block switching.")
            }
            Section {
                ForEach(switching.ignoredApps.sorted(), id: \.self) { id in
                    appRow(id)
                }
                Button("Add Apps…", systemImage: "plus") { choosingApps = true }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").font(.callout)
                }
            } header: {
                Text("Ignored Apps")
            } footer: {
                Text("Audio from these apps won’t trigger a switch or delay the return. Your earbuds can still switch on their own.")
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .fileImporter(isPresented: $choosingApps, allowedContentTypes: [.applicationBundle],
                      allowsMultipleSelection: true, onCompletion: addApps)
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
        .fileDialogConfirmationLabel("Add")
        .fileDialogMessage("Choose apps to ignore when switching playback.")
    }

    private var preferredPlayback: some View {
        let sources = sony.multipoint.paired
        let localKey = SonySource.localAddress.map(DeviceHistory.identifier)
        let selected = switching.preferredSource
        return Picker("Preferred playback device", selection: Binding(
            get: { switching.preferredSource }, set: switching.prefer)) {
            Text("No Preference").tag(String?.none)
            if let localKey { Text("This Mac").tag(Optional(localKey)) }
            ForEach(sources.filter { $0.playbackKey != localKey }) { source in
                Text(source.name).lineLimit(1).tag(Optional(source.playbackKey))
            }
            if let selected, selected != localKey, !sources.contains(where: { $0.playbackKey == selected }) {
                Text("Saved Device").tag(Optional(selected))
            }
        }
        .disabled(!switching.enabled || history.key == nil)
        .help("Enable multipoint on your earbuds to see other paired devices.")
    }

    private func appRow(_ id: String) -> some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        let name = url?.deletingPathExtension().lastPathComponent ?? id
        return HStack {
            if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().frame(width: 22, height: 22).accessibilityHidden(true)
            }
            Text(name).lineLimit(1).truncationMode(.middle).help(id)
            Spacer()
            Button("Remove \(name)", systemImage: "minus.circle") {
                switching.setIgnored(id, ignored: false)
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).help("Remove \(name)")
        }
    }

    private func addApps(_ result: Result<[URL], Error>) {
        error = nil
        do {
            for url in try result.get() {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty else {
                    error = "Couldn’t identify \(url.lastPathComponent)."
                    continue
                }
                switching.setIgnored(id, ignored: true)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct ShortcutSettings: View {
    @ObservedObject var shortcuts: GlobalShortcuts

    var body: some View {
        Form {
            Section {
                Toggle("Use global shortcuts", isOn: Binding(
                    get: { shortcuts.enabled }, set: shortcuts.setEnabled))
                Picker("Modifier keys", selection: Binding(
                    get: { shortcuts.modifiers }, set: shortcuts.setModifiers)) {
                    ForEach(ShortcutModifiers.allCases, id: \.self) { modifiers in
                        Text(modifiers.label).tag(modifiers)
                    }
                }
                if let error = shortcuts.error {
                    LabeledContent {
                        Button("Retry", action: shortcuts.update)
                    } label: {
                        Label(error, systemImage: "exclamationmark.triangle")
                    }
                }
            } footer: {
                Text("Reconnect and Use This Mac work with a saved pair even when disconnected. Other shortcuts require normal earbud audio. Choose Off to release a key.")
            }
            Section {
                ForEach(PlaybackShortcut.allCases) { shortcut in
                    Picker(shortcut.label, selection: Binding(
                        get: { shortcuts.key(shortcut) }, set: { shortcuts.assign($0, to: shortcut) }
                    )) {
                        Text("Off").tag("")
                        Divider()
                        ForEach(PlaybackShortcut.keys, id: \.self) { key in
                            Text(shortcuts.modifiers.rawValue + key).tag(key)
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Key Assignments")
                    Spacer()
                    Button("Reset Keys", action: shortcuts.reset).disabled(shortcuts.choices.isEmpty)
                        .controlSize(.small)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
