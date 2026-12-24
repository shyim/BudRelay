import SwiftUI
import Charts
import CoreBluetooth

struct DeviceInfoView: View {
    @ObservedObject var audio: DeviceManager
    @ObservedObject var scanner: FastPairManager
    @ObservedObject var sony: SonyControls
    @ObservedObject var history: DeviceHistory
    @EnvironmentObject private var connection: EarbudConnection
    @State private var pane = Pane.overview
    @Environment(\.scenePhase) private var scenePhase

    private enum Pane: String, CaseIterable {
        case overview = "Overview", battery = "Battery", usage = "Usage", devices = "Devices", history = "History"
    }

    private var target: BluetoothOutput? {
        guard scanner.bluetoothState == .poweredOn, let output = audio.output,
              output.canMonitor else { return nil }
        return output
    }

    private var panes: [Pane] {
        if target?.isGenericHeadset ?? (history.profile.genericHeadset == true) {
            return [.overview, .battery, .history]
        }
        guard let target, target == sony.output else { return Pane.allCases }
        return Pane.allCases.filter { pane in
            switch pane {
            case .usage: return sony.playback.supported
            case .devices: return sony.multipoint.available
            default: return true
            }
        }
    }

    private var status: ConnectionStatus {
        ConnectionStatus(selected: audio.output?.canMonitor == true || audio.output?.isLDAC == true,
                         available: connection.available, ldac: audio.ldacActive, restoring: connection.restoring,
                         powered: scanner.bluetoothState == .poweredOn, matching: target != nil && target == sony.output,
                         retrying: sony.reconnecting, failed: sony.error != nil, settings: sony.settings,
                         telemetryOnly: sony.capabilities?.telemetryOnly == true)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Device info", selection: $pane) {
                ForEach(panes, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 24).padding(.top, 14)
            if history.key == nil && pane != .history {
                ContentUnavailableView("No Headphones Yet", systemImage: "headphones",
                    description: Text("Select compatible headphones as your Mac’s audio output to see details."))
            } else {
                switch pane {
                case .history:
                    ConnectionHistoryView(log: connection.log, sony: sony, target: target,
                                          unauthorized: scanner.bluetoothState == .unauthorized)
                case .overview:
                    EarbudOverview(history: history, sony: sony, status: status, online: target != nil && target == sony.output)
                        .id(history.key)
                case .battery:
                    let online = target != nil && target == sony.output &&
                        target.map { DeviceHistory.identifier($0.uid) } == history.key
                    BatteryHistoryView(history: history, live: online ? sony.settings.batteries : nil,
                                       single: history.profile.singleBattery || target?.isGenericHeadset == true ||
                                           (online && sony.capabilities?.headphones == true),
                                       chargeLimit: sony.earbuds.batteryCare == true ? Int(sony.earbuds.chargeLimit ?? 100) : 100)
                case .usage:
                    UsageView(history: history)
                case .devices:
                    if let target, target == sony.output {
                        PairedDevicesView(sony: sony, output: target).id(target.uid)
                    } else {
                        ContentUnavailableView("Paired Devices Unavailable", systemImage: "earbuds",
                            description: Text("Use normal Bluetooth audio and select your earbuds to manage connections."))
                    }
                }
            }
            if pane == .overview, let failure = connection.failure {
                Text(failure).font(.callout).padding()
            } else if pane != .history, let error = sony.error, let target {
                HStack {
                    Text(error).font(.callout)
                    Button("Retry") { sony.connect(to: target) }
                }.padding()
            }
        }
        .onChange(of: panes) { if !panes.contains(pane) { pane = .overview } }
        .formStyle(.grouped)
        .frame(minWidth: 444, minHeight: 455)
        .toolbar {
            if pane == .overview && connection.destination != nil && !audio.ldacActive && audio.output?.canMonitor != true {
                ReconnectButton(selected: false, compact: true).labelStyle(.titleOnly)
            }
            if pane != .history && (sony.reconnecting || sony.checkingConnection) {
                ProgressView().controlSize(.small)
                    .accessibilityLabel(sony.reconnecting ? "Reconnecting earbud controls" : "Checking earbuds")
            }
            Button("Refresh", systemImage: "arrow.clockwise") {
                guard let target else { return }
                if sony.output == target { sony.refreshInfo() } else { sony.connect(to: target) }
            }
            .disabled(pane == .history || target == nil || sony.pending || sony.checkingConnection || sony.reconnecting)
            .help("Refresh Device Info")
        }
        .sonyControls(sony, for: .info, output: target, bluetooth: scanner.bluetoothState)
        .task(id: pane == .overview && scenePhase == .active && target?.hasSonyService == true) {
            guard pane == .overview, scenePhase == .active, target?.hasSonyService == true else { return }
            // A bud may have rejoined without a status notification.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                if sony.settings.leftConnected != true || sony.settings.rightConnected != true {
                    sony.checkConnection()
                }
            }
        }
    }
}

private struct EarbudOverview: View {
    @ObservedObject var history: DeviceHistory
    @ObservedObject var sony: SonyControls
    let status: ConnectionStatus
    let online: Bool
    @State private var name = ""
    private var model: String {
        if online, let name = sony.capabilities?.reportedName ?? sony.output?.name { return name }
        return history.profile.model ?? "Unavailable"
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Model", value: model)
                if online, let level = sony.settings.headphoneBattery?.battery {
                    LabeledContent("Battery") { HeadphoneBatteryLabel(battery: level) }
                } else if online && sony.output?.isGenericHeadset == true {
                    LabeledContent("Battery", value: "Unavailable")
                }
                if online, let signal = sony.signalStrength {
                    LabeledContent("Signal strength", value: "\(signal) dBm").monospacedDigit()
                }
                if online, case .mdr2(let version, _) = sony.capabilities?.version {
                    LabeledContent("Sony protocol", value: "MDR v2")
                        .help("Version bytes " + version.map { String(format: "%02X", $0) }.joined(separator: " "))
                }
                HStack {
                    TextField("Nickname", text: $name, prompt: Text(model))
                        .onSubmit(save)
                    Button("Save", action: save).disabled(name == history.profile.name)
                }
                if history.profile.genericHeadset != true {
                    LabeledContent("Firmware", value: (online ? sony.settings.firmware : nil) ?? history.profile.firmware ?? "Unavailable")
                }
                if let date = history.profile.connectedAt {
                    LabeledContent("Last connected", value: date.formatted(date: .abbreviated, time: .shortened))
                }
            } footer: {
                Text("Your nickname stays on this Mac. Last connected shows when the Mac last selected this device for audio.")
            }
            Section("Connection") {
                connectionRow("Mac Audio", status.audio)
                if online && sony.output?.hasSonyService == true { connectionRow("Sony Controls", status.controls) }
                if online && sony.capabilities?.functions.contains(0x11) == true {
                    connectionRow("Left Earbud", status.left)
                    connectionRow("Right Earbud", status.right)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear { name = history.profile.name }
    }

    private func connectionRow(_ title: String, _ value: String) -> some View {
        LabeledContent(title) {
            Text(value).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("connection.\(title)")
    }

    private func save() {
        history.rename(name)
        name = history.profile.name
    }
}

private struct BatteryHistoryView: View {
    @ObservedObject var history: DeviceHistory
    let live: Batteries?
    let single: Bool
    let chargeLimit: Int
    @State private var selectedPart = BatteryPart.left
    private var part: BatteryPart { single ? .headphones : selectedPart }
    @State private var clear = false

    private struct Reading: Identifiable {
        let id: Date
        let level: Int
        let segment: Int
        let charging: Bool
    }

    private func readings(at now: Date) -> [Reading] {
        var points: [Reading] = []
        var segment = 0
        var session: Date?
        for sample in history.profile.samples where (0...86400).contains(now.timeIntervalSince(sample.date)) {
            let battery = part.reading(in: sample.values)
            guard let level = battery.level else { segment += 1; continue }
            if let previous = points.last, sample.date.timeIntervalSince(previous.id) > 300 || session != sample.session {
                segment += 1
            }
            session = sample.session
            points.append(Reading(id: sample.date, level: level, segment: segment, charging: battery.charging))
        }
        return points
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            let now = Date()
            let points = readings(at: now)
            let online = live != nil
            Form {
                Section {
                    if let live, !single || live.headphones != nil {
                        BatteryStrip(batteries: live, previous: history.profile.lastReports ?? [:])
                    } else if let previous = history.profile.lastReports, !previous.isEmpty {
                        BatteryDetails(status: BatteryStatus(live: Batteries(), previous: previous))
                    } else if single {
                        LabeledContent("Battery", value: "Unavailable")
                    }
                    if !single {
                        let estimate = online ? history.profile.remainingMinutes(at: now) : nil
                        LabeledContent("Estimated listening time", value: estimate.map { duration($0) } ?? (online ? "Learning…" : "Unavailable"))
                    }
                } footer: {
                    if !single {
                        Text("Based on the first earbud likely to run out. Needs 10 minutes of playback and a drop of at least 2% in each earbud.")
                    }
                }
                Section {
                    HStack {
                        if single {
                            Label("Headphones", systemImage: "headphones")
                        } else {
                            Picker("Battery", selection: $selectedPart) {
                                ForEach(BatteryPart.earbuds, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                        }
                        Spacer()
                        if let latest = points.last {
                            Text("\(latest.id.formatted(date: .omitted, time: .shortened)) · \(latest.level)%")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    if !points.isEmpty {
                        if points.count >= 2 {
                            Chart(points) { point in
                                LineMark(x: .value("Time", point.id), y: .value("Battery", point.level),
                                         series: .value("Session", point.segment))
                                PointMark(x: .value("Time", point.id), y: .value("Battery", point.level))
                                    .symbolSize(point.charging ? 36 : 12)
                                    .foregroundStyle(point.charging ? Color.signal : Color.accentColor)
                                    .accessibilityLabel(point.id.formatted(date: .abbreviated, time: .shortened))
                                    .accessibilityValue("\(point.level) percent" + (point.charging ? ", charging" : ""))
                            }
                            .chartYScale(domain: 0...100)
                            .chartXAxis {
                                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                                    AxisGridLine()
                                    if let first = points.first, let last = points.last,
                                       last.id.timeIntervalSince(first.id) < 600 {
                                        AxisValueLabel(format: .dateTime.hour().minute().second())
                                    } else {
                                        AxisValueLabel(format: .dateTime.hour().minute())
                                    }
                                }
                            }
                            .chartYAxis {
                                AxisMarks(values: [0, 50, 100]) { mark in
                                    AxisGridLine()
                                    AxisValueLabel { if let level = mark.as(Int.self) { Text("\(level)%") } }
                                }
                            }
                            .frame(height: 108)
                        } else {
                            Text("The chart will appear after the next reading.").foregroundStyle(.secondary)
                        }
                    } else {
                        Text("No readings for this battery yet.").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Battery History")
                }
                if history.profile.genericHeadset != true {
                    ChargingHistorySection(log: history.profile.charging ?? ChargingLog(), part: part,
                                           live: live.map { part.reading(in: $0) },
                                           target: part == .chargingCase ? 100 : chargeLimit, now: now)
                        .id(part)
                }
                Section {
                    HStack(spacing: 14) {
                        Toggle("Save 24 hours on this Mac", isOn: Binding(
                            get: { history.keepHistory }, set: history.setKeepHistory))
                            .toggleStyle(.switch)
                        Button("Clear History…") { clear = true }
                            .disabled(!history.profile.hasReadings)
                    }
                } footer: {
                    Text(single ? "Turning this off removes saved 24-hour readings for all headphones." :
                        "Turning this off removes saved 24-hour readings for all headphones. Daily totals have a separate setting under Usage.")
                }
            }
        }
        .alert("Clear battery history for this device?", isPresented: $clear) {
            Button("Clear History", role: .destructive) { history.clearSamples() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(history.profile.genericHeadset == true ? "This removes saved readings for these headphones." :
                "This removes saved readings, charging sessions and daily drain totals for this device.")
        }
    }

    private func duration(_ minutes: Int) -> String {
        if minutes < 1 { return "Less than a minute" }
        return "About " + Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

struct ChargingHistorySection: View {
    let log: ChargingLog
    let part: BatteryPart
    let live: Battery?
    let target: Int
    let now: Date
    @State private var expanded = false

    var body: some View {
        let sessions = log.sessions.filter {
            $0.part == part && (0...86400).contains(now.timeIntervalSince($0.start))
        }.reversed()
        Section {
            if let latest = sessions.first {
                row(latest)
                if sessions.count > 1 {
                    DisclosureGroup("Earlier readings (\(sessions.count - 1))", isExpanded: $expanded) {
                        ForEach(Array(sessions.dropFirst())) { row($0) }
                    }
                }
            } else {
                Text("No charging recorded in the last 24 hours.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Charging History · \(part.rawValue)")
        } footer: {
            if sessions.contains(where: \.betweenReadings) {
                Text("While disconnected, only the change in level is known. It doesn’t tell us when charging started or stopped.")
            }
        }
    }

    private func row(_ session: ChargeSession) -> some View {
        let active = !session.finished && live?.charging == true && (0..<300).contains(now.timeIntervalSince(session.end))
        let name = session.betweenReadings ? "Between readings" : active ? "Charging" : "Charging observed"
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(name, systemImage: session.betweenReadings ? "arrow.up.right" : "bolt.fill")
                    .foregroundStyle(active ? Color.signal : Color.primary)
                Spacer()
                if let gain = session.gained, gain > 0 {
                    Text("+\(gain) points").monospacedDigit()
                        .accessibilityLabel("Gained \(gain) percentage points")
                }
            }
            HStack {
                Text(range(session))
                Spacer()
                if let from = session.firstLevel, let to = session.lastLevel {
                    Text(from == to ? "\(to)%" : "\(from)% → \(to)%")
                } else {
                    Text("Level unavailable")
                }
            }.font(.callout.monospacedDigit()).foregroundStyle(Color.detail)
            if active, live?.level == session.lastLevel, let minutes = session.minutes(to: target, at: now) {
                let duration = Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
                Text("About \(duration) to \(target)%").font(.callout.weight(.medium)).foregroundStyle(Color.signal)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func range(_ session: ChargeSession) -> String {
        let today = Calendar.current.isDate(now, inSameDayAs: session.start)
        let start = session.start.formatted(date: today ? .omitted : .abbreviated, time: .shortened)
        guard !Calendar.current.isDate(session.start, equalTo: session.end, toGranularity: .minute) else { return start }
        let end = session.end.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }
}

private struct PairedDevicesView: View {
    @ObservedObject var sony: SonyControls
    let output: BluetoothOutput
    @State private var selection: SonySource?

    var body: some View {
        let state = sony.multipoint
        Form {
            Section {
                if let connected = state.sources {
                    ForEach(connected) { row($0) }
                    if connected.isEmpty { Text("No connected devices") }
                } else {
                    if state.enabled == false && sony.restoreMultipoint {
                        LabeledContent("Multipoint is off") {
                            RestoreMultipointButton(sony: sony, output: output)
                        }
                        Text(sony.canReconnect ? "Restoring may briefly disconnect your earbuds." :
                            "Pause playback and finish calls to restore multipoint.").font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text(state.enabled == false ? "Enable multipoint in Audio Controls." : "Waiting for the device list…")
                    }
                }
                if let error = sony.sourceError { Text(error).foregroundStyle(.secondary) }
            } header: {
                Text("Connected")
            } footer: {
                if let limit = state.connectionLimit, state.sources?.count == limit {
                    Text("All connections are in use. Disconnect another device before connecting a saved one.")
                }
            }
            if !state.paired.isEmpty {
                Section {
                    let others = state.paired.filter { $0.slot == 0 }
                    ForEach(others) { row($0) }
                    if others.isEmpty { Text("No other paired devices").foregroundStyle(.secondary) }
                } header: {
                    Text("Other Paired Devices")
                } footer: {
                    if let capacity = state.capacity {
                        Text("\(state.paired.count) of \(capacity) pairings saved on the earbuds. Disconnecting keeps a pairing.")
                    }
                }
            }
        }
        .disabled(sony.pending || sony.playback.inCall)
        .alert(selection?.slot == 0 ? "Connect to this device?" : "Disconnect this device?",
               isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } }),
               presenting: selection) { source in
            Button(source.slot == 0 ? "Connect" : "Disconnect") {
                guard sony.multipoint.paired.contains(source) else { return }
                sony.setConnection(source.slot == 0 ? .connect : .disconnect, id: source.id, on: output)
            }
            Button("Cancel", role: .cancel) {}
        } message: { source in
            Text("This changes the connection between your earbuds and \(source.name). Playback may be interrupted.")
        }
    }

    private func row(_ device: SonySource) -> some View {
        HStack {
            Image(systemName: device.isLocal || device.deviceClass == 1 ? "laptopcomputer" :
                    device.deviceClass == 2 ? "smartphone" : "dot.radiowaves.left.and.right")
                .frame(width: 20).accessibilityHidden(true)
            Text(device.displayName).lineLimit(1).truncationMode(.middle).help(device.displayName)
            if device.id == sony.multipoint.activeID {
                Image(systemName: "speaker.wave.2.fill").accessibilityLabel("Playback device")
            }
            Spacer()
            if !device.isLocal {
                let operation: SonyMultipoint.Connection = device.slot == 0 ? .connect : .disconnect
                Button(device.slot == 0 ? "Connect…" : "Disconnect…") { selection = device }
                    .disabled(sony.multipoint.connectionCommand(operation, id: device.id, local: SonySource.localAddress) == nil)
            }
        }
    }
}

private struct UsageView: View {
    @ObservedObject var history: DeviceHistory

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            let stats = ListeningStats(history.profile.samples, at: timeline.date)
            Form {
                Section {
                    statistic("Playback", duration(stats.seconds))
                    statistic("Both earbuds", duration(stats.together))
                    statistic("Listening sessions", String(stats.sessions))
                } header: {
                    Text("Observed in the last 24 hours")
                } footer: {
                    Text("Pauses, reconnects and gaps over five minutes split sessions.")
                }
                Section {
                    side("Left", stats.left)
                    side("Right", stats.right)
                    statistic("During shared playback", stats.together > 0
                        ? "L \(stats.sharedLeftDrop)%  ·  R \(stats.sharedRightDrop)%" : "—")
                } header: {
                    Text("Battery drain")
                } footer: {
                    Text("Hourly rates need 10 minutes and a 2% drop per side. Battery capacity is unavailable.")
                    if !history.keepHistory { Text("Save readings between launches under Battery.") }
                }
                Section {
                    Toggle("Save 30 days of daily totals", isOn: Binding(
                        get: { history.profile.drainTrend != nil }, set: history.setDrainTrend))
                        .toggleStyle(.switch)
                    if let trend = history.profile.drainTrend {
                        let comparison = trend.comparison(at: timeline.date)
                        trendRow("Last 7 days", comparison.recent)
                        trendRow("Previous 23 days", comparison.earlier)
                    }
                } header: {
                    Text("Drain during shared playback")
                } footer: {
                    if history.profile.drainTrend != nil {
                        Text("Each period needs 30 minutes and a 3% drop on both sides. Volume and noise control can affect the rate. Turning this off deletes daily totals for this pair.")
                    } else {
                        Text("Compare how quickly both earbuds drain over time. Only daily playback duration and percentage drops are saved on this Mac.")
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func statistic(_ label: String, _ value: String) -> some View {
        LabeledContent(label) { Text(value).foregroundStyle(.secondary).textSelection(.enabled) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("usage." + label)
    }

    private func trendRow(_ label: String, _ total: DrainTrend.Totals) -> some View {
        let value: String
        if let rates = total.rates {
            let left = rates.left.formatted(.number.precision(.fractionLength(1)))
            let right = rates.right.formatted(.number.precision(.fractionLength(1)))
            value = "L \(left)%  ·  R \(right)% per hour"
        } else {
            value = total.seconds > 0 ? "Learning · " + duration(total.seconds) : "No readings"
        }
        return statistic(label, value)
    }

    private func duration(_ seconds: TimeInterval) -> String {
        if seconds <= 0 { return "—" }
        if seconds < 60 { return "< 1 min" }
        return Duration.seconds(Int(seconds)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    private func side(_ name: String, _ side: ListeningStats.Side) -> some View {
        let value = side.rate.map { $0.formatted(.number.precision(.fractionLength(1))) + "% per hour" } ?? "Learning…"
        return statistic(name, duration(side.seconds) + "  ·  " + value)
    }
}
