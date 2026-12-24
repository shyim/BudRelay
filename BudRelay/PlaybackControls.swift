import SwiftUI

struct PlaybackControls: View {
    @ObservedObject var sony: SonyControls
    var compact = false

    private var media: SonyPlayback { sony.playback }
    private var source: String { sony.multipoint.activeSource?.displayName ?? "Earbuds" }
    private var title: String { media.inCall ? media.status : (media.title ?? source) }
    private var detail: String {
        if media.inCall { return source }
        if sony.macAudioIdle { return "Mac audio idle" }
        guard media.title != nil else { return media.status }
        return [media.artist, source].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(compact ? .headline : .body.weight(.semibold))
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                .help(sony.macAudioIdle ? "The earbuds report playback, but no app is sending audio to them from this Mac." :
                    "\(title) — \(detail)")
                Spacer(minLength: 0)
                HStack(spacing: compact ? 2 : 6) {
                    control(.previous)
                    control(media.toggle, primary: true)
                    control(.next)
                }
                .fixedSize()
                .disabled(sony.pending || !media.enabled)
            }
            if let error = sony.playbackError {
                Text(error).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func control(_ action: MediaAction, primary: Bool = false) -> some View {
        Button {
            sony.controlPlayback(action)
        } label: {
            Image(systemName: action.symbol)
                .font(.system(size: primary ? (compact ? 28 : 32) : 15, weight: .medium))
                .foregroundStyle(primary ? Color.sound : Color.primary)
                .frame(width: primary ? 36 : 30, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.label)
        .help("\(action.label) — \(source)")
    }
}

struct PlaybackOptions: View {
    @ObservedObject var sony: SonyControls
    @ObservedObject var switching: AutomaticSwitching

    var body: some View {
        if let destination = sony.multipoint.otherSource, sony.playback.supported {
            Button("Switch to \(destination.displayName) and Play", systemImage: "play.fill") {
                sony.selectSource(destination.id, resume: true)
            }
            .disabled(sony.pending || sony.playback.inCall)
            Divider()
        }
        if let autoPause = sony.playback.autoPause {
            Toggle("Pause When Earbuds Are Removed", isOn: Binding(
                get: { autoPause }, set: sony.setAutoPause))
                .disabled(sony.pending || sony.playback.inCall)
            Divider()
        }
        Toggle("Switch to Mac Automatically", isOn: Binding(
            get: { switching.enabled }, set: switching.setEnabled))
        if switching.enabled {
            Toggle("Switch Back When Mac Audio Stops", isOn: Binding(
                get: { switching.returnWhenIdle }, set: switching.setReturnWhenIdle))
            if let until = switching.pausedUntil {
                Text("Paused until \(until, style: .time)")
                Button("Resume Automatic Switching", action: switching.resume)
            } else {
                if let until = switching.stayUntil {
                    Text("Staying on this Mac until \(until, style: .time)")
                    Button("End Stay on This Mac", action: switching.endStay)
                } else if sony.multipoint.activeSource?.isLocal == true {
                    Menu("Stay on This Mac") {
                        Button("For 15 Minutes") { switching.stay(until: Date().addingTimeInterval(900)) }
                        Button("For 1 Hour") { switching.stay(until: Date().addingTimeInterval(3600)) }
                    }
                    .disabled(sony.pending || sony.playback.inCall)
                    .help("Temporarily stop BudRelay from switching away. Your earbuds can still switch on their own.")
                }
                Menu("Pause Automatic Switching") {
                    Button("For 15 Minutes") { switching.pause(until: Date().addingTimeInterval(900)) }
                    Button("For 1 Hour") { switching.pause(until: Date().addingTimeInterval(3600)) }
                }
            }
        }
    }
}

struct SwitchSourceButton: View {
    @ObservedObject var sony: SonyControls

    var body: some View {
        if let destination = sony.multipoint.otherSource {
            Button("Switch to \(destination.displayName)", systemImage: "arrow.left.arrow.right") {
                sony.selectSource(destination.id)
            }
            .disabled(sony.pending || sony.playback.inCall)
            .help("Switch playback to \(destination.displayName) (⌘3)")
        }
    }
}
