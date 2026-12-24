import SwiftUI

struct ReconnectButton: View {
    @EnvironmentObject private var connection: EarbudConnection
    let selected: Bool
    var compact = false

    var body: some View {
        if connection.busy {
            if connection.macStep == .switching {
                Text("Switching…").foregroundStyle(.secondary)
            } else {
                Button("Cancel", role: .cancel, action: connection.cancelReconnect)
                    .help("Cancel reconnecting")
            }
        } else if !selected && compact && !connection.genericDestination {
            Menu {
                Button("Use This Mac", systemImage: "laptopcomputer") { connection.useThisMac() }
                Button(title, systemImage: "earbuds") { connection.reconnect() }
            } label: {
                Text("Use This Mac")
            } primaryAction: {
                connection.useThisMac()
            }
            .fixedSize()
            .disabled(!connection.canReconnect)
            .help("Connect the earbuds and switch playback to this Mac. Use the menu to reconnect only.")
        } else {
            Button {
                connection.reconnect(controlsOnly: selected)
            } label: {
                Label(title, systemImage: selected ? "arrow.clockwise" : "headphones")
            }
            .disabled(!connection.canReconnect)
            .help(selected ? "Refresh the device connection" : "Connect and select this device for Mac audio")
        }
    }

    private var title: String {
        if selected { return "Refresh Device Connection" }
        if compact { return connection.available ? "Use for Audio" : "Reconnect" }
        let name = connection.destination?.target.displayName ?? "Headphones"
        return connection.available ? "Use \(name) for Audio" : "Reconnect \(name)"
    }
}

struct RememberedEarbuds: View {
    @EnvironmentObject private var connection: EarbudConnection
    @EnvironmentObject private var history: DeviceHistory
    @EnvironmentObject private var scanner: FastPairManager
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            summary
            if let target = connection.destination?.target {
                BatteryDetails(status: BatteryStatus(live: Batteries(), previous: history.reports(for: target)))
            }
        }
    }

    private var summary: some View {
        HStack(spacing: compact ? 8 : 14) {
            if connection.genericDestination || history.profile.singleBattery {
                Image(systemName: "headphones").font(compact ? .title2 : .largeTitle).accessibilityHidden(true)
            } else {
                EarbudPair(size: compact ? 19 : 29).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(history.profile.name.isEmpty || connection.destination.map({ DeviceHistory.identifier($0.target.uid) }) != history.key
                     ? (connection.destination?.target.displayName ?? "Headphones") : history.profile.name)
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if connection.busy { ProgressView().controlSize(.small).accessibilityLabel(detail) }
            ReconnectButton(selected: false, compact: true)
                .labelStyle(.titleOnly)
                .controlSize(compact ? .small : .regular)
        }
    }

    private var detail: String {
        if scanner.bluetoothState == .unauthorized { return "Allow Bluetooth in Privacy & Security." }
        if scanner.bluetoothState != .poweredOn { return "Bluetooth unavailable" }
        if connection.restoring { return connection.progress.rawValue }
        if let step = connection.macStep { return step.rawValue }
        if let error = connection.failure { return error }
        return connection.available ? "Available for Mac audio" : "Last used headphones"
    }
}

struct MacSourceStatus: View {
    @EnvironmentObject private var connection: EarbudConnection

    var body: some View {
        if let step = connection.macStep {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(step.rawValue).foregroundStyle(.secondary)
                Spacer()
                if step != .switching {
                    Button("Cancel", action: connection.cancelReconnect).controlSize(.small)
                }
            }.padding(.horizontal, 8)
        } else if let message = connection.failure {
            HStack(alignment: .firstTextBaseline) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                Button("Dismiss", systemImage: "xmark.circle.fill", action: connection.dismissFailure)
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
            }.padding(.horizontal, 8)
        }
    }
}

struct ConnectionHistoryView: View {
    @ObservedObject var log: ConnectionHistory
    @ObservedObject var sony: SonyControls
    @EnvironmentObject private var connection: EarbudConnection
    let target: BluetoothOutput?
    let unauthorized: Bool
    @State private var expanded: UUID?
    @State private var confirmClear = false
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            if log.entries.isEmpty {
                ContentUnavailableView("No Recent Events", systemImage: "clock",
                    description: Text("Bluetooth, audio and control changes appear here."))
            } else {
                List(log.entries) { entry in
                    if let (message, action) = entry.event.help {
                        DisclosureGroup(isExpanded: Binding(
                            get: { expanded == entry.id }, set: { expanded = $0 ? entry.id : nil }
                        )) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(message).font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let action { fix(action) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.bottom, 8)
                        } label: { row(entry) }
                    } else {
                        row(entry).padding(.leading, 16)
                    }
                }
                .listStyle(.inset)
                .scrollBounceBehavior(.basedOnSize)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Text("The last 80 events from the past 24 hours stay on this Mac. Names and Bluetooth addresses are excluded.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Clear History…") { confirmClear = true }
                    Spacer()
                    Button(copied ? "Copied" : "Copy Log", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        let text = log.entries.map {
                            $0.date.formatted(date: .abbreviated, time: .standard) + "   " + $0.title
                        }.joined(separator: "\n")
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(text, forType: .string)
                    }
                }.disabled(log.entries.isEmpty)
            }.padding(18)
        }
        .onAppear { log.trim() }
        .onChange(of: log.entries.first?.date) { copied = false }
        .alert("Clear connection history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive, action: log.clear)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes connection events from this Mac. Your earbud settings and battery history will stay the same.")
        }
    }

    private func row(_ entry: ConnectionHistory.Entry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: entry.event.symbol).foregroundStyle(.secondary)
                .frame(width: 20).accessibilityHidden(true)
            Text(entry.title)
            Spacer()
            Text(entry.date, format: .dateTime.hour().minute().second())
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                .help(entry.date.formatted(date: .abbreviated, time: .standard))
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func fix(_ action: ConnectionEvent.Fix) -> some View {
        if unauthorized {
            Button("Allow Bluetooth Access…", action: Navigation.bluetoothPrivacy)
        } else {
            switch action {
            case .bluetooth:
                Button("Bluetooth Settings…", action: Navigation.bluetoothSettings)
            case .sound:
                Button("Sound Settings…", action: Navigation.soundSettings)
            case .multipoint where sony.restoreMultipoint && target != nil:
                if let target { RestoreMultipointButton(sony: sony, output: target) }
            case .sources, .multipoint:
                if let target, target == sony.output {
                    Button("Refresh Devices", action: sony.refreshSources).disabled(sony.pending || connection.busy)
                } else if connection.canReconnect {
                    ReconnectButton(selected: target != nil)
                }
            case .controls, .reconnect:
                if connection.canReconnect {
                    ReconnectButton(selected: target != nil)
                } else if target == nil && !connection.busy {
                    Button("Bluetooth Settings…", action: Navigation.bluetoothSettings)
                }
            }
        }
    }
}
