import Foundation

// Sony MDR v2, table 1. Packet layouts confirmed on the WF-1000XM6.
// https://github.com/mos9527/SonyHeadphonesClient/blob/6d6296ad48e02d58a9d1eb65a6f546a3a8069824/libmdr/include/mdr/Generated/ProtocolV2T1.hpp
struct SoundTuning {
    static let codecQuery: [UInt8] = [0x12, 2]
    static let effectQuery: [UInt8] = [0x12, 3]

    private(set) var codec: String?
    private(set) var ambientRange: ClosedRange<Int>?
    private(set) var voiceRange: ClosedRange<Int>?
    private(set) var eqAvailable = false
    private(set) var isExtreme = false
    private(set) var dseeAvailable = false
    private(set) var dseeAuto: Bool?
    private(set) var dseeActive: Bool?
    private(set) var chatAvailable = false
    private(set) var chatEnabled: Bool?
    private(set) var chatting = false
    private(set) var sensitivity: UInt8?
    private(set) var duration: UInt8?
    private(set) var durations: [Int] = []

    static func queries(_ functions: Set<UInt8>) -> [[UInt8]] {
        var result = [[UInt8]]()
        if functions.contains(0x6d) { result.append([0x60, 0x19]) }
        if functions.contains(0x57) { result.append([0x52, 4]) }
        if functions.contains(0xe2) { result += [[0xe0, 1], [0xe2, 1], [0xe6, 1]] }
        if functions.contains(0x13) { result.append(effectQuery) }
        if functions.contains(0xfc) { result += [[0xf0, 12], [0xf2, 12], [0xf6, 12], [0xfa, 12]] }
        return result
    }

    mutating func clearSource() {
        codec = nil
        dseeActive = nil
    }

    mutating func update(_ p: [UInt8]) -> Bool {
        guard p.count >= 3 else { return false }
        switch (p[0], p[1]) {
        case (0x13, 2), (0x15, 2):
            guard p.count == 3 else { return false }
            let names: [UInt8: String] = [1: "SBC", 2: "AAC", 0x10: "LDAC", 0x20: "aptX", 0x21: "aptX HD", 0x30: "LC3"]
            codec = names[p[2]]
        case (0x61, 0x19):
            // Each supported mode has a minimum, maximum and step.
            guard (1...2).contains(p[2]), p.count == 3 + Int(p[2]) * 4 else { return false }
            var ranges: [UInt8: ClosedRange<Int>] = [:]
            for i in stride(from: 3, to: p.count, by: 4) {
                guard p[i] <= 1, ranges[p[i]] == nil, p[i + 1] >= 1, p[i + 1] < p[i + 2],
                      p[i + 2] <= 20, p[i + 3] == 1 else { return false }
                ranges[p[i]] = Int(p[i + 1])...Int(p[i + 2])
            }
            guard let normal = ranges[0] else { return false }
            ambientRange = normal
            voiceRange = ranges[1]
        case (0x53, 4), (0x55, 4):
            guard p.count >= 4, p.count == 4 + Int(p[3]), p[2] <= 1 else { return false }
            eqAvailable = p[2] == 0
        case (0xe1, 1):
            guard p.count == 3 else { return false }
            isExtreme = p[2] == 2
        case (0xe3, 1), (0xe5, 1):
            guard p.count == 3, p[2] <= 1 else { return false }
            dseeAvailable = p[2] == 0
        case (0xe7, 1), (0xe9, 1):
            guard p.count == 3, p[2] <= 1 else { return false }
            dseeAuto = p[2] == 1
        case (0x13, 3), (0x15, 3):
            guard p.count == 4, p[2] == 2, p[3] <= 2 else { return false }
            dseeActive = p[3] == 1
        case (0xf1, 12):
            guard p.count == 6, p[3] > 0, p[3] < p[4], p[4] < p[5] else { return false }
            durations = p.dropFirst(3).map(Int.init)
        case (0xf3, 12), (0xf5, 12):
            guard p.count == 4, p[2] <= 1, p[3] <= 1 else { return false }
            chatAvailable = p[2] == 0
            chatting = p[3] == 1
        case (0xf7, 12), (0xf9, 12):
            guard p.count == 4, p[2] <= 1, p[3] <= 1 else { return false }
            chatEnabled = p[2] == 0
        case (0xfb, 12), (0xfd, 12):
            guard p.count == 4, p[2] <= 2, p[3] <= 3 else { return false }
            sensitivity = p[2]
            duration = p[3]
        default: return false
        }
        return true
    }

}

enum SoundChange: Equatable {
    case equalizer(UInt8, [Int])
    case transparency(level: Int, voice: Bool)
    case dsee(Bool)
    case chat(Bool)
    case chatOptions(sensitivity: UInt8, duration: UInt8)

    var query: [UInt8] {
        switch self {
        case .equalizer: [0x56, 4]
        case .transparency: [0x66, 0x19]
        case .dsee: [0xe6, 1]
        case .chat: [0xf6, 12]
        case .chatOptions: [0xfa, 12]
        }
    }

    func command(in settings: SonySettings) -> [UInt8]? {
        let sound = settings.sound
        switch self {
        case .equalizer(let id, let bands):
            guard settings.writablePresets.contains(where: { $0.id == id }),
                  bands.count == 10, bands.allSatisfy({ (-6...6).contains($0) }) else { return nil }
            return [0x58, 4, id, 10] + bands.map { UInt8($0 + 6) }
        case .transparency(let level, let voice):
            guard let range = voice ? sound.voiceRange : sound.ambientRange, range.contains(level),
                  let mode = settings.mode, var packet = settings.command(for: mode) else { return nil }
            packet[5] = voice ? 1 : 0
            packet[6] = UInt8(level)
            return packet
        case .dsee(let auto):
            guard sound.isExtreme, sound.dseeAvailable, sound.dseeAuto != nil else { return nil }
            return [0xe8, 1, auto ? 1 : 0]
        case .chat(let enabled):
            guard sound.chatAvailable, sound.chatEnabled != nil else { return nil }
            // Sony uses 0 for On. Keep preview mode off.
            return [0xf8, 12, enabled ? 0 : 1, 1]
        case .chatOptions(let sensitivity, let duration):
            guard sound.chatAvailable, sound.chatEnabled == true, sound.sensitivity != nil, sound.duration != nil,
                  sound.durations.count == 3, sensitivity <= 2, duration <= 3 else { return nil }
            return [0xfc, 12, sensitivity, duration]
        }
    }

    func matches(_ settings: SonySettings) -> Bool {
        let sound = settings.sound
        switch self {
        case .equalizer(let id, let bands): return settings.preset == id && settings.equalizerBands == bands
        case .transparency(let level, let voice): return settings.ambientLevel == level && settings.voiceFocus == voice
        case .dsee(let value): return sound.dseeAuto == value
        case .chat(let value): return sound.chatEnabled == value
        case .chatOptions(let sensitivity, let duration):
            return sound.sensitivity == sensitivity && sound.duration == duration
        }
    }
}
