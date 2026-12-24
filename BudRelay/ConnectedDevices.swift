import SwiftUI

struct MultipointChange {
    let output: BluetoothOutput
    let enabled: Bool
}

extension View {
    func confirmMultipoint(_ proposal: Binding<MultipointChange?>, sony: SonyControls) -> some View {
        let enable = proposal.wrappedValue?.enabled == true
        return alert(enable ? "Turn on multipoint?" : "Turn off multipoint?",
            isPresented: Binding(get: { proposal.wrappedValue != nil }, set: { if !$0 { proposal.wrappedValue = nil } }),
            presenting: proposal.wrappedValue) { change in
                Button(change.enabled ? "Turn On" : "Turn Off") {
                    sony.setMultipoint(change.enabled, on: change.output)
                }.disabled(!sony.canReconnect || sony.pending || sony.output != change.output)
                Button("Cancel", role: .cancel) {}
            } message: { change in
                Text(change.enabled
                     ? "Your earbuds may briefly disconnect. Once they reconnect, connect your second device in its Bluetooth settings."
                     : "Your earbuds will connect to one device at a time. The second device will disconnect and audio may briefly move to the Mac speakers.")
            }
    }
}

struct RestoreMultipointButton: View {
    @ObservedObject var sony: SonyControls
    let output: BluetoothOutput

    var body: some View {
        Button("Restore") {
            guard sony.restoreMultipoint, sony.multipoint.enabled == false else { return }
            sony.setMultipoint(true, on: output)
        }
        .accessibilityLabel("Restore multipoint")
        .help("Allow two devices to connect. The earbuds may briefly disconnect.")
        .controlSize(.small)
        .disabled(!sony.canReconnect || sony.pending || sony.output != output)
    }
}

struct ConnectedDevices: View {
    @ObservedObject var sony: SonyControls
    @EnvironmentObject private var connection: EarbudConnection
    @EnvironmentObject private var switching: AutomaticSwitching
    @State private var proposal: MultipointChange?

    var body: some View {
        let state = sony.multipoint
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text("Connected Devices").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if state.enabled == false, let output = sony.output {
                    if sony.restoreMultipoint {
                        RestoreMultipointButton(sony: sony, output: output)
                    } else {
                        Button("Enable Multipoint…") { proposal = MultipointChange(output: output, enabled: true) }
                            .controlSize(.small).disabled(!sony.canReconnect)
                    }
                } else {
                    SwitchSourceButton(sony: sony)
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
                Menu {
                    Button("Refresh Devices", systemImage: "arrow.clockwise", action: sony.refreshSources)
                    if state.enabled == true, let output = sony.output {
                        Button(sony.canReconnect ? "Turn Off Multipoint…" : "Pause to Turn Off Multipoint") {
                            proposal = MultipointChange(output: output, enabled: false)
                        }.disabled(!sony.canReconnect)
                    }
                    Divider()
                    PlaybackOptions(sony: sony, switching: switching)
                } label: {
                    Image(systemName: switching.pausedUntil == nil ? "ellipsis.circle" : "pause.circle.fill")
                        .font(.title3)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Playback Options")
                .help("Playback options and automatic switching")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            if let sources = state.sources {
                ForEach(sources) { source in
                    sourceRow(source, state: state)
                }
            }
            if let until = switching.pausedUntil {
                Button("Resume Switching · Paused until \(until.formatted(date: .omitted, time: .shortened))", action: switching.resume)
                    .font(.callout)
                    .buttonStyle(.link)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
            }
            if let error = sony.sourceError, connection.failure != error {
                HStack(alignment: .firstTextBaseline) {
                    detail(error)
                    Spacer(minLength: 0)
                    Button("Refresh", action: sony.refreshSources).controlSize(.small)
                }.padding(.trailing, 8)
            } else if state.enabled == false && sony.restoreMultipoint {
                detail(sony.canReconnect ? "Multipoint is off. Restoring it may briefly disconnect the earbuds." :
                    "Multipoint is off. Pause playback and finish calls to restore it.")
            } else if state.enabled == false {
                detail(sony.canReconnect ? "Connect a phone and your Mac at the same time." : "Pause playback and finish calls to enable multipoint.")
            } else if state.sources == nil {
                detail("Waiting for the earbud device list…")
            } else if state.sources?.count != 2 {
                detail("Connect a second device to switch playback.")
            } else if !state.supportsSwitch {
                detail("Start playback on the other device to switch.")
            }
        }
        .disabled(sony.pending || connection.busy)
        .confirmMultipoint($proposal, sony: sony)
    }

    private func sourceRow(_ source: SonySource, state: SonyMultipoint) -> some View {
        let requestMac = source.isLocal && source.id != state.activeID && state.sources?.count == 2 && state.supportsSwitch
        let name = requestMac ? "Use This Mac" : source.displayName
        let icon = source.isLocal || source.deviceClass == 1 ? "laptopcomputer" :
            source.deviceClass == 2 ? "smartphone" : "dot.radiowaves.left.and.right"
        let selected = source.id == state.activeID
        let canSwitch = !sony.playback.inCall && state.supportsSwitch && state.sources?.count == 2
        let label = HStack(spacing: 9) {
            Image(systemName: "checkmark").font(.body.weight(.semibold))
                .frame(width: 14).opacity(selected ? 1 : 0)
            Image(systemName: icon).frame(width: 18)
            Text(name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if sony.switchingTo == source.id { ProgressView().controlSize(.small) }
        }
        .frame(minHeight: 26)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(selected ? "Current playback device" : "Connected")
        .accessibilityAddTraits(selected ? .isSelected : [])

        return Group {
            if canSwitch && !selected {
                Button {
                    if requestMac { connection.useThisMac() } else { sony.selectSource(source.id) }
                } label: { label }
                    .buttonStyle(SoundRowStyle())
                    .help("Switch playback to \(source.displayName)")
            } else {
                label.padding(.horizontal, 8)
                    .accessibilityAddTraits(.isStaticText)
                    .help(selected ? "Current playback device" : name)
            }
        }
    }

    private func detail(_ message: String) -> some View {
        Text(message).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
    }
}
