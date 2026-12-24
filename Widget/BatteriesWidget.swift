import SwiftUI
import WidgetKit

struct BatteryEntry: TimelineEntry {
    let date: Date
    let reading: BatteryWidgetMessage?
}

struct BatteryProvider: TimelineProvider {
    func placeholder(in context: Context) -> BatteryEntry {
        let now = Date()
        return BatteryEntry(date: now, reading: BatteryWidgetMessage(sampled: now,
            levels: [76, 72, 90], charging: [false, false, true]))
    }

    func getSnapshot(in context: Context, completion: @escaping (BatteryEntry) -> Void) {
        if context.isPreview { completion(placeholder(in: context)); return }
        Task { @MainActor in
            BatteryWidgetRequest().fetch { completion(BatteryEntry(date: Date(), reading: $0)) }
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BatteryEntry>) -> Void) {
        Task { @MainActor in
            BatteryWidgetRequest().fetch { reading in
                let now = Date()
                var entries = [BatteryEntry(date: now, reading: reading)]
                if let reading {
                    entries.append(BatteryEntry(date: reading.sampled.addingTimeInterval(900), reading: nil))
                }
                completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(600))))
            }
        }
    }
}

struct BatteryWidgetView: View {
    let entry: BatteryEntry
    @Environment(\.widgetFamily) private var family
    private let names = ["Left", "Right", "Case"]
    private let icons = ["earbud.left", "earbud.right", "airpods.chargingcase"]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(entry.reading?.levels.count == 1 ? "Headphones" : "Batteries",
                  systemImage: entry.reading?.levels.count == 1 ? "headphones" : "earbuds")
                .font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if let reading = entry.reading {
                if reading.levels.count == 1 {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 5) {
                            if reading.charging[0] { Image(systemName: "bolt.fill").accessibilityLabel("Charging") }
                            Text(reading.levels[0].map { "\($0)%" } ?? "—")
                                .font(.largeTitle.weight(.medium)).monospacedDigit()
                        }
                        if let level = reading.levels[0] {
                            ProgressView(value: Double(level), total: 100)
                                .tint(level <= 20 ? .orange : .green)
                                .accessibilityHidden(true)
                        }
                    }
                } else if family == .systemSmall {
                    ForEach(0..<3, id: \.self) { i in
                        HStack(spacing: 4) {
                            Text(names[i]).font(.caption)
                            Spacer(minLength: 2)
                            value(reading, i)
                        }.accessibilityElement(children: .combine)
                    }
                } else {
                    HStack(spacing: 14) {
                        ForEach(0..<3, id: \.self) { i in
                            VStack(spacing: 4) {
                                HStack(spacing: 3) {
                                    Image(systemName: icons[i]).accessibilityHidden(true)
                                    Text(names[i]).font(.caption)
                                }
                                value(reading, i)
                                ProgressView(value: Double(reading.levels[i] ?? 0), total: 100)
                                    .tint((reading.levels[i] ?? 100) <= 20 ? .orange : .green)
                                    .opacity(reading.levels[i] == nil ? 0 : 1)
                                    .accessibilityHidden(true)
                            }.frame(maxWidth: .infinity)
                                .accessibilityElement(children: .combine)
                        }
                    }
                }
                Spacer(minLength: 0)
                Text("Updated \(reading.sampled, style: .time)").font(.caption2)
                    .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            } else {
                Text("Open BudRelay, connect your headphones and enable the battery widget in Settings.")
                    .font(.caption).foregroundStyle(.secondary).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(.background, for: .widget)
    }

    private func value(_ reading: BatteryWidgetMessage, _ index: Int) -> some View {
        HStack(spacing: 2) {
            if reading.charging[index] {
                Image(systemName: "bolt.fill").font(.caption2).accessibilityLabel("Charging")
            }
            if let level = reading.levels[index] {
                Text("\(level)%")
            } else {
                Text("—").accessibilityLabel("Unavailable")
            }
        }.font(family == .systemSmall ? .body.weight(.medium) : .title3.weight(.semibold)).monospacedDigit()
    }
}

@main
struct EarbudBatteriesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: BatteryWidgetMessage.kind, provider: BatteryProvider()) { entry in
            BatteryWidgetView(entry: entry)
        }
        .configurationDisplayName("Earbud Batteries")
        .description("See your headset or individual earbud and case levels. Enable the battery widget in BudRelay Settings.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
