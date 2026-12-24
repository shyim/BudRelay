#if BUDRELAY_LDAC
import SwiftUI
import UniformTypeIdentifiers

extension LDACStatus {
    var detail: String? {
        switch phase {
        case .connecting: "Connecting…"
        case .waiting: "Waiting for audio"
        case .streaming: targetKbps.map { "\($0) kbps" } ?? "Streaming"
        case .stopping: "Stopping…"
        case .restoring: "Restoring Bluetooth…"
        default: nil
        }
    }

    var volumeTitle: String {
        switch volume {
        case .hardware: "Earbud volume"
        case .software: "Software volume"
        case nil: "Volume"
        }
    }
}

struct LDACControl: View {
    @EnvironmentObject private var session: LDACSession
    @EnvironmentObject private var connection: EarbudConnection
    @ObservedObject var audio: DeviceManager
    @ObservedObject var sony: SonyControls
    var command = false
    @Environment(\.openSettings) private var openSettings

    private var busy: Bool {
        session.status.phase == .stopping || session.status.phase == .restoring
    }

    private var blocker: String? {
        if session.running { return nil }
        return connection.busy ? "Connecting earbuds…" : session.startBlocker(for: audio.output, sony: sony)
    }

    var body: some View {
        if !session.running && !session.driverReady {
            Button("Set Up LDAC…", systemImage: "waveform") {
                UserDefaults.standard.set(SettingsPane.audio.rawValue, forKey: "settingsPane")
                openSettings()
                NSApp.activate()
            }
        } else if command {
            Button(session.running ? "Stop LDAC" : "Start LDAC") { change(!session.running) }
                .disabled(blocker != nil || busy)
        } else {
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(.secondary).accessibilityHidden(true)
                Text("LDAC").fontWeight(.medium)
                if session.status.phase == .streaming {
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        let sample = session.status.liveSample(at: tick.date)
                        let stalling = session.status.persistentStall(at: tick.date)
                        Text(stalling ? "Repeated stalls" : sample.map { "\($0.measured) kbps · \($0.quality)" } ?? "Measuring…")
                            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                            .help(stalling ? "Three or more seconds with slow packet delivery. Try Mac Bluetooth." :
                                "Measured audio bitrate and peak send delay")
                    }
                } else if let detail = session.status.detail ?? blocker {
                    Text(detail).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                        .help(session.status.phase == .streaming ? "Adaptive bitrate target" : detail)
                }
                Spacer(minLength: 2)
                Toggle("LDAC", isOn: Binding(get: { session.running && !busy }, set: change))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(blocker != nil || busy)
                    .accessibilityLabel("LDAC playback")
                    .accessibilityHint(session.status.detail ?? blocker ?? "Stream Mac audio over LDAC")
            }
            .frame(minHeight: 26)
            .help(session.running ? "Turn off LDAC to use Sony controls." :
                "Select Sound Quality in Earbud Settings (⌘6). LDAC temporarily takes over Bluetooth playback.")
        }
    }

    private func change(_ enabled: Bool) {
        if enabled {
            if let target = audio.output { session.start(target, sony: sony) }
        } else {
            if session.status.phase == .streaming {
                let alert = NSAlert()
                alert.messageText = "Stop LDAC while audio is playing?"
                alert.informativeText = "Sound may switch to your Mac speakers. Pause playback first to avoid this."
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Stop LDAC")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
            }
            session.stop(restoreNative: true)
        }
    }
}

// Keep the switch reachable during takeover, even before the virtual output appears.
struct LDACConnecting: View {
    @EnvironmentObject private var session: LDACSession
    @ObservedObject var audio: DeviceManager
    @ObservedObject var sony: SonyControls

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(session.targetName ?? "LDAC Audio", systemImage: "earbuds").font(.headline)
            LDACControl(audio: audio, sony: sony)
            if session.status.phase == .waiting || session.status.phase == .streaming {
                Text("Choose btpipe Output in Sound Settings before playing audio.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Sound Settings…", action: Navigation.soundSettings)
            }
        }
    }
}

struct LDACFailure: View {
    @EnvironmentObject private var session: LDACSession

    var body: some View {
        if case let .failed(message) = session.status.phase {
            HStack(alignment: .firstTextBaseline) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Dismiss", systemImage: "xmark.circle.fill", action: session.dismissFailure)
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .padding(8)
        }
    }
}

struct LDACSettings: View {
    @EnvironmentObject private var history: DeviceHistory
    @EnvironmentObject private var session: LDACSession
    @State private var installerFailed = false
    @State private var choosingApps = false
    @State private var appError: String?

    var body: some View {
        Section {
            LabeledContent("LDAC Playback") {
                if session.driverReady {
                    Label("Driver ready", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                } else {
                    Button("Open Installer…") {
                        installerFailed = LDACDriver.installer.map { !NSWorkspace.shared.open($0) } ?? true
                    }
                }
            }
            if installerFailed && !session.driverReady {
                Text("Couldn’t open the installer. Rebuild the LDAC app and try again.")
            }
        } footer: {
            if session.driverReady {
                Text("Choose Sound Quality in Earbud Settings (⌘6), then turn on LDAC in Audio Controls or the menu bar. Calls and source switching may be interrupted.")
            } else {
                Text("The btpipe Output driver adds system-wide volume controls for LDAC. Installation requires an administrator. Restart your Mac after installation.")
            }
        }
        .onAppear { session.refreshDriver() }
        if let model = history.profile.model.flatMap(SonyAdapter.Model.init(reported:)),
           model.allowsLDAC, history.key == session.pairKey {
            preferences
        } else {
            Text("Select a supported device for Mac audio to configure LDAC preferences.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var preferences: some View {
        Section {
            Picker("Preferred audio", selection: binding(\.preferLDAC)) {
                Text("Mac Bluetooth").tag(false)
                Text("LDAC").tag(true)
            }
            Toggle("Start LDAC on connection", isOn: binding(\.automatic))
                .disabled(!session.preference.preferLDAC || !session.driverReady)
        } header: {
            Text(history.profile.model ?? "Headphones")
        } footer: {
            Text(session.pairKey == nil ? "Select your earbuds as the Mac output first." :
                 "On the next connection, start LDAC only with Sound Quality selected, this Mac active and playback idle.")
        }
        .disabled(session.pairKey == nil)
        Section {
            Toggle("Return to Bluetooth after repeated stalls", isOn: binding(\.fallbackOnStalls))
                .disabled(session.pairKey == nil)
            Toggle("Return to Bluetooth for calls", isOn: binding(\.nativeForCalls))
                .disabled(session.pairKey == nil)
            Toggle("Restore LDAC after calls", isOn: Binding(
                get: { session.rules.resumeAfterCall }, set: session.setCallReturn))
                .disabled(session.pairKey == nil || !session.preference.nativeForCalls)
            if session.awaitingCallEnd {
                LabeledContent("Waiting for the call to end") {
                    Button("Stay on Bluetooth", action: session.cancelAutomation)
                }
            }
        } footer: {
            Text("Three consecutive seconds of slow packet delivery can trigger a return. Calls and recording apps can also trigger a switch. Audio may briefly move to the speakers.")
        }
        Section {
            ForEach(session.rules.apps.keys.sorted(), id: \.self) { id in
                let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?
                    .deletingPathExtension().lastPathComponent ?? id
                HStack {
                    Picker(selection: Binding(get: { session.rules.apps[id] ?? .native },
                                               set: { session.setRule(id, to: $0) })) {
                        Text("Mac Bluetooth").tag(CodecRules.Choice.native)
                        Text("LDAC").tag(CodecRules.Choice.ldac)
                    } label: {
                        Text(name).lineLimit(1).truncationMode(.middle).help(id)
                    }
                    .accessibilityLabel("Audio for \(name)")
                    Button("Remove \(name)", systemImage: "minus.circle") { session.setRule(id, to: nil) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Remove \(name)")
                }
            }
            Button("Add Apps…", systemImage: "plus") { choosingApps = true }
            if let appError { Label(appError, systemImage: "exclamationmark.triangle").font(.callout) }
        } header: {
            Text("App Preferences")
        } footer: {
            Text("Switch when a listed app comes to the front and playback is idle. This changes audio for the whole Mac. Unlisted apps keep the current connection.")
        }
        .disabled(session.pairKey == nil || !session.driverReady)
        .fileImporter(isPresented: $choosingApps, allowedContentTypes: [.applicationBundle],
                      allowsMultipleSelection: true) { result in
            appError = nil
            do {
                for url in try result.get() {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty else {
                        appError = "Couldn’t identify \(url.lastPathComponent)."
                        continue
                    }
                    if session.rules.apps[id] == nil { session.setRule(id, to: .native) }
                }
            } catch { appError = error.localizedDescription }
        }
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
        .fileDialogConfirmationLabel("Add")
    }

    private func binding(_ key: WritableKeyPath<CodecPreference, Bool>) -> Binding<Bool> {
        Binding(get: { session.preference[keyPath: key] }, set: { session.setPreference(key, $0) })
    }
}

struct LDACLinkView: View {
    let status: LDACStatus
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            VStack(alignment: .leading, spacing: 6) {
                if let target = status.targetKbps {
                    LabeledContent("Encoder target", value: "\(target) kbps")
                }
                if let sample = status.liveSample(at: tick.date) {
                    if status.persistentStall(at: tick.date) {
                        Label("Repeated delays can interrupt playback.", systemImage: "exclamationmark.triangle")
                    }
                    LabeledContent("Peak send time") {
                        Text("\(sample.peakMS, format: .number.precision(.fractionLength(1))) ms")
                    }
                    .help("Slowest packet submission in the last sample. A longer delay can indicate congestion.")
                }
            }.font(.callout.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}
#endif
