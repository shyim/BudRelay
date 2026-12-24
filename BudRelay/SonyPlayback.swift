import Foundation

// MDR v2 table 1. The WF-1000XM6 advertises controller A1. Other
// controllers have different layouts, including different call flags.
// https://github.com/mos9527/SonyHeadphonesClient/blob/6d6296ad48e02d58a9d1eb65a6f546a3a8069824/libmdr/src/HeadphonesV2.cpp
enum MediaAction: UInt8 {
    case previous = 3, play = 7, pause = 1, next = 2

    var label: String {
        switch self {
        case .previous: "Previous Track"
        case .play: "Play"
        case .pause: "Pause"
        case .next: "Next Track"
        }
    }

    var symbol: String {
        switch self {
        case .previous: "backward.fill"
        case .play: "play.circle.fill"
        case .pause: "pause.circle.fill"
        case .next: "forward.fill"
        }
    }
}

struct SonyPlayback {
    enum State: UInt8 { case unknown, playing, paused, stopped }
    static let statusQuery: [UInt8] = [0xa2, 1]
    static let trackQuery: [UInt8] = [0xa6, 1]
    static let autoPauseQuery: [UInt8] = [0xf6, 1]

    private(set) var supported = false
    private var supportsAutoPause = false
    private(set) var autoPause: Bool?
    private(set) var state: State?
    private(set) var inCall = false
    private(set) var enabled = false
    private(set) var title: String?
    private(set) var artist: String?

    var toggle: MediaAction { state == .playing ? .pause : .play }
    var status: String {
        if inCall { return "Call in Progress" }
        if !enabled { return "Playback Unavailable" }
        switch state {
        case .playing: return "Playing"
        case .paused: return "Paused"
        case .stopped: return "Stopped"
        default: return "Playback"
        }
    }

    mutating func configure(_ functions: Set<UInt8>) -> [[UInt8]] {
        self = Self()
        supported = functions.contains(0xa1)
        supportsAutoPause = functions.contains(0xf1)
        var requests = supported ? [Self.statusQuery, Self.trackQuery] : []
        if supportsAutoPause { requests.append(Self.autoPauseQuery) }
        return requests
    }

    mutating func sourceChanged() {
        title = nil
        artist = nil
        state = nil
        enabled = false
    }

    @discardableResult
    mutating func update(_ packet: [UInt8]) -> Bool {
        guard packet.count >= 2, packet[1] == 1 else { return false }
        switch packet[0] {
        case 0xa3, 0xa5:
            guard supported, packet.count == 5, packet[2] <= 1, let value = State(rawValue: packet[3]),
                  packet[4] <= 1 else { return false }
            state = value
            inCall = packet[4] == 1
            enabled = packet[2] == 0 && !inCall
            if inCall || value == .stopped { title = nil; artist = nil }
        case 0xa7, 0xa9:
            // Four status + length-prefixed UTF-8 fields: title, album, artist, genre.
            guard supported, !inCall else { return false }
            var offset = 2
            var names = [String?]()
            for _ in 0..<4 {
                guard offset + 2 <= packet.count else { return false }
                let status = packet[offset]
                let end = offset + 2 + Int(packet[offset + 1])
                guard end <= packet.count else { return false }
                let value = String(bytes: packet[offset + 2..<end], encoding: .utf8)?
                    .components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                names.append(status == 2 && value?.isEmpty == false ? value : nil)
                offset = end
            }
            guard offset == packet.count else { return false }
            title = names[0]
            artist = names[2]
        case 0xf7, 0xf9:
            guard supportsAutoPause, packet.count == 3, packet[2] <= 1 else { return false }
            autoPause = packet[2] == 0
        default: return false
        }
        return true
    }

    func command(_ action: MediaAction) -> [UInt8]? {
        guard enabled, !inCall, state != nil else { return nil }
        if action == .play || action == .pause {
            guard toggle == action else { return nil }
        }
        return [0xa4, 1, 0, action.rawValue]
    }

    func autoPauseCommand(_ value: Bool) -> [UInt8]? {
        guard let autoPause, autoPause != value, !inCall else { return nil }
        return [0xf8, 1, value ? 0 : 1]
    }
}

// This action only follows an explicit Switch and Play request. Wait for
// a new playback status after Sony confirms the destination.
enum PlaybackResume {
    case wait, play, finished, cancel

    static func decision(target: String, active: String?, playback: SonyPlayback) -> Self {
        guard target == active, playback.supported, !playback.inCall else { return .cancel }
        if playback.state == .playing { return .finished }
        guard playback.enabled, playback.state == .paused || playback.state == .stopped else { return .wait }
        return .play
    }
}
