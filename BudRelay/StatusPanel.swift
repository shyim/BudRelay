import SwiftUI

@MainActor
final class StatusPanel {
    enum Notice {
        case connected
        case low([LowBatteryAlerts.Part])
        case charged(Int)
        case uneven(UnevenDrain.Warning)
        case switched(SourceSwitch, () -> Void)
    }

    private var panel: NSPanel?
    private var dismissal: Task<Void, Never>?
    private(set) var notice: Notice?
    private var readings = Batteries()

    var visibleSwitch: SourceSwitch? {
        if case .switched(let change, _) = notice { return change }
        return nil
    }

    func refresh(_ batteries: Batteries, for name: String) {
        guard case .connected = notice, batteries != readings, batteries != Batteries() else { return }
        show(.connected, for: name, batteries: batteries)
    }

    func show(_ notice: Notice, for name: String, batteries: Batteries) {
        guard let screen = NSScreen.main else { return }
        if case .switched = self.notice, case .connected = notice { return }
        self.notice = notice
        readings = batteries
        let window = panel ?? NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless],
                                      backing: .buffered, defer: false)
        panel = window
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let content = StatusCard(name: name, batteries: batteries, notice: notice) { [weak self] in self?.close() }
        let host = NSHostingView(rootView: content)
        window.contentView = host
        let size = host.fittingSize
        let area = screen.visibleFrame
        window.setFrame(NSRect(x: area.maxX - size.width - 16, y: area.maxY - size.height - 12,
                               width: size.width, height: size.height), display: true)
        window.orderFrontRegardless()
        dismissal?.cancel()
        dismissal = Task { [weak self] in
            let duration = if case .connected = notice { 6 } else { 12 }
            try? await Task.sleep(for: .seconds(duration))
            if !Task.isCancelled { self?.close() }
        }
    }

    func close() {
        dismissal?.cancel()
        dismissal = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        notice = nil
    }
}

private struct StatusCard: View {
    let name: String
    let batteries: Batteries
    let notice: StatusPanel.Notice
    let close: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            if batteries.headphones != nil {
                Image(systemName: "headphones").font(.system(size: 36)).foregroundStyle(Color.sound)
                    .accessibilityHidden(true)
            } else {
                EarbudPair(size: 32)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(name).font(.headline)
                    Spacer()
                    Button("Close", systemImage: "xmark.circle.fill", action: close)
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                        .foregroundStyle(.secondary).font(.title3)
                        .help("Dismiss")
                }
                switch notice {
                case .connected:
                    Label("Connected", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.signal).font(.callout)
                    BatteryStrip(batteries: batteries)
                case .low(let parts):
                    Label("Low Battery · " + parts.map(\.rawValue).joined(separator: ", "),
                          systemImage: "battery.25percent").font(.callout.weight(.medium))
                    BatteryStrip(batteries: batteries)
                case .charged(let target):
                    Label(target == 100 ? "Both earbuds fully charged" : "Both earbuds at 80% or more",
                          systemImage: "battery.100percent")
                        .foregroundStyle(Color.signal).font(.callout.weight(.medium))
                    BatteryStrip(batteries: batteries)
                case .uneven(let warning):
                    Text("\(warning.faster.rawValue) earbud used \(warning.points) percentage points more battery.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    BatteryStrip(batteries: batteries)
                case .switched(let change, let undo):
                    let source = change.to.id.uppercased() == SonySource.localAddress ? "this Mac" : change.to.name
                    Text("Switched to \(source)").lineLimit(2)
                    Button("Switch Back") { close(); undo() }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: 348)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.quaternary) }
    }
}
