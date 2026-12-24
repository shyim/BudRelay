// WF-1000XM6, MDR v2. Function IDs belong to their respective tables.
// https://github.com/mos9527/SonyHeadphonesClient/tree/6d6296ad48e02d58a9d1eb65a6f546a3a8069824/libmdr/include/mdr/Generated
enum EarbudChange {
    case priority(UInt8), powerOff(UInt8), headGestures(Bool), sidetone(Bool)
    case batteryCare(Bool), autoPowerSave(Bool), singleEarbud(Bool)
    case guidance(Bool), guidanceVolume(Int8)
    case microphoneGesture(Bool), muteTone(Bool)
    case quickLayout(side: Int, layout: SonyQuickAccess.Layout)
    case quickAccess(side: Int, action: UInt8, service: UInt8)
    case preset(side: Int, value: UInt8)
    case gesture(side: Int, preset: UInt8, action: UInt8, value: UInt8)
}

struct EarbudWrite: Equatable {
    let table: SonyTable
    let command: [UInt8]

    fileprivate init(_ command: [UInt8], on table: SonyTable = .audio) {
        self.table = table
        self.command = command
    }

    var query: [UInt8] { [command[0] - 2, command[1]] }
    var changesPriority: Bool { command[0] == 0xe8 }

    func confirms(_ packet: [UInt8], on table: SonyTable) -> Bool {
        guard self.table == table, packet.count >= 3, packet[0] == command[0] - 1,
              packet[1] == command[1] else { return false }
        switch command[0] {
        case 0x48:
            // Only the reply includes the language. Only the write requests feedback.
            return packet.count == (command[1] == 1 ? 4 : 3) && packet[2] == command[2]
        case 0xe8:
            return (3...4).contains(packet.count) && packet[2] == command[2]
        case 0x28:
            // Auto Power Save reports the active effect in the last byte.
            return packet.count == command.count && packet[2] == command[2]
        default:
            return packet.dropFirst() == command.dropFirst()
        }
    }
}

struct EarbudSettings {
    static let priorities: [UInt8: String] = [0: "Sound Quality", 1: "Stable Connection", 2: "Low Latency (Beta)"]
    static let powerOptions: [UInt8: String] = [
        0: "After 5 Minutes", 1: "After 30 Minutes", 2: "After 1 Hour", 3: "After 3 Hours",
        4: "After 15 Minutes", 0x10: "When Removed", 0x11: "Never"
    ]

    private(set) var priority: UInt8?
    private(set) var priorities: [UInt8] = []
    private(set) var priorityEnabled = false
    private(set) var powerOff: UInt8?
    private(set) var powerOptions: [UInt8] = []
    private var savedTimer: UInt8?
    private(set) var headGestures: Bool?
    private(set) var sidetone: Bool?
    private(set) var singleEarbud: Bool?
    private var identifiedSwitches = Set<UInt8>()
    private(set) var batteryCare: Bool?
    private(set) var chargeLimit: UInt8?
    private(set) var careAvailable = false
    private(set) var autoPowerSave: Bool?
    private(set) var savingThreshold: UInt8?
    private(set) var savingActive: Bool?
    private(set) var limitedFunctions: Set<UInt8> = []
    var hasPowerStatus: Bool {
        !audio.contains(0x2b) || (savingThreshold != nil && savingActive != nil)
    }
    private(set) var guidance: Bool?
    private(set) var canToggleGuidance = false
    private(set) var language: UInt8?
    private(set) var guidanceVolume: Int8?
    private(set) var touch = SonyTouch()
    private(set) var quickAccess = SonyQuickAccess()
    private var supportsMicrophoneGesture = false
    private(set) var microphoneGesture: Bool?
    private(set) var muteTone: Bool?
    private var audio: Set<UInt8> = []
    private var peripherals: Set<UInt8> = []

    mutating func rememberQuickAccess(_ identifiers: [UInt8]) {
        quickAccess.remember(identifiers)
    }

    mutating func startRefresh() {
        self = Self(audio: audio, peripherals: peripherals)
    }

    mutating func configure(_ functions: Set<UInt8>, on table: SonyTable) {
        switch table {
        case .audio:
            audio = functions
            priority = nil
            priorities = []
            priorityEnabled = false
            powerOff = nil
            powerOptions = []
            savedTimer = nil
            headGestures = nil
            identifiedSwitches = []
            sidetone = nil
            singleEarbud = nil
            autoPowerSave = nil
            savingThreshold = nil
            savingActive = nil
            limitedFunctions = []
            touch = SonyTouch()
            quickAccess = SonyQuickAccess()
        case .peripherals:
            peripherals = functions
            batteryCare = nil
            chargeLimit = nil
            careAvailable = false
            guidance = nil
            canToggleGuidance = false
            language = nil
            guidanceVolume = nil
            supportsMicrophoneGesture = false
            microphoneGesture = nil
            muteTone = nil
        }
    }

    func queries(on table: SonyTable) -> [[UInt8]] {
        var result = [[UInt8]]()
        if table == .peripherals {
            if peripherals.contains(0xf9) { result += [[0xf0, 11], [0xf6, 11]] }
            if peripherals.contains(0x42) { result += [[0x40, 1], [0x46, 1], [0x46, 0x20]] }
            if peripherals.contains(0x22) { result += [[0x20, 1], [0x22, 1], [0x26, 1]] }
            return result
        }
        if audio.contains(0xe7) { result += [[0xe0, 5], [0xe2, 5], [0xe6, 5]] }
        if audio.contains(0x25) { result += [[0x20, 5], [0x26, 5]] }
        if audio.contains(0xff) { result.append([0xf6, 0x0f]) }
        if audio.contains(0xd1) { result.append([0xd0, 0xd1, 1]) }
        if audio.contains(0xd4) { result.append([0xd0, 0xd4, 1]) }
        if audio.contains(0x2b) { result += [[0x20, 11], [0x26, 11]] }
        if audio.contains(0xfd) { result += [[0xf0, 13], [0xf6, 13]] }
        if audio.contains(0xf3) { result += [[0xf0, 3], [0xf2, 3], [0xf6, 3], [0xfa, 3]] }
        return result
    }

    mutating func update(_ p: [UInt8], on table: SonyTable) -> Bool {
        guard p.count >= 3 else { return false }
        if table == .peripherals {
            // These are preferences for the in-call gesture, not live mute state.
            if p[1] == 11 && peripherals.contains(0xf9) {
                switch p[0] {
                case 0xf1:
                    supportsMicrophoneGesture = p == [0xf1, 11, 0]
                    microphoneGesture = nil
                    muteTone = nil
                    return supportsMicrophoneGesture
                case 0xf7, 0xf9:
                    guard supportsMicrophoneGesture, p.count == 4, p[2] <= 1, p[3] <= 1 else { return false }
                    microphoneGesture = p[2] == 0
                    muteTone = p[3] == 0
                    return true
                default: return false
                }
            }
            // Battery Care lives on table 2. Table 1 reuses the same codes for batteries.
            if p[1] == 1 && [0x21, 0x23, 0x25, 0x27, 0x29].contains(p[0]) {
                guard peripherals.contains(0x22) else { return false }
                switch p[0] {
                case 0x21:
                    guard p.count == 3, (1...100).contains(p[2]) else { return false }
                    chargeLimit = p[2]
                case 0x23, 0x25:
                    guard p.count == 4, p[2] <= 1, p[3] <= 1 else { return false }
                    careAvailable = p[2] == 0
                default:
                    guard p.count == 3, p[2] <= 1 else { return false }
                    batteryCare = p[2] == 0
                }
                return true
            }
            guard peripherals.contains(0x42) else { return false }
            switch (p[0], p[1]) {
            case (0x41, 1):
                guard p.count >= 8, p[6] <= 1, p.count == 8 + Int(p[7]) else { return false }
                canToggleGuidance = p[6] == 1
            case (0x47, 1):
                guard p.count == 4, p[2] <= 1 else { return false }
                guidance = p[2] == 0
                language = p[3]
            case (0x47, 0x20):
                let volume = Int8(bitPattern: p[2])
                guard p.count == 3, (-2...2).contains(volume) else { return false }
                guidanceVolume = volume
            default: return false
            }
            return true
        }

        switch (p[0], p[1]) {
        case (0xe1, 5):
            let end = 3 + Int(p[2])
            guard audio.contains(0xe7), end < p.count, p.count == end + 1 + Int(p[end]),
                  Set(p[3..<end]).count == p[2] else { return false }
            priorities = p[3..<end].filter { Self.priorities[$0] != nil }
        case (0xe3, 5), (0xe5, 5):
            guard audio.contains(0xe7), p.count == 4, p[2] <= 1, p[3] <= 1 else { return false }
            priorityEnabled = p[2] == 0
        case (0xe7, 5), (0xe9, 5):
            guard audio.contains(0xe7), priorities.contains(p[2]),
                  p.count == 3 || (p.count == 4 && p[3] <= 2) else { return false }
            priority = p[2]
        case (0x21, 5):
            guard audio.contains(0x25), p.count == 3 + Int(p[2]),
                  Set(p.dropFirst(3)).count == p[2] else { return false }
            powerOptions = p.dropFirst(3).filter { Self.powerOptions[$0] != nil }
        case (0x27, 5), (0x29, 5):
            guard audio.contains(0x25), p.count == 4, powerOptions.contains(p[2]),
                  Self.powerOptions[p[3]] != nil else { return false }
            powerOff = p[2]
            savedTimer = p[3]
        case (0xf7, 0x0f), (0xf9, 0x0f):
            guard audio.contains(0xff), p.count == 3, p[2] <= 1 else { return false }
            headGestures = p[2] == 0
        case (0x21, 11):
            // Low-battery threshold, then one counted function list per table.
            guard audio.contains(0x2b), p.count >= 5, (1...100).contains(p[2]) else { return false }
            let end = 4 + Int(p[3])
            guard end < p.count, p.count == end + 1 + Int(p[end]) else { return false }
            savingThreshold = p[2]
            limitedFunctions = Set(p[4..<end])
        case (0x27, 11), (0x29, 11):
            guard audio.contains(0x2b), p.count == 4, p[2] <= 1, p[3] <= 1 else { return false }
            autoPowerSave = p[2] == 0
            savingActive = p[3] == 0
        case (0xd1, 0xd1), (0xd1, 0xd4):
            // Verify model-dependent Boolean slot titles before requesting values.
            let slot = p[1]
            guard audio.contains(slot) else { return false }
            let key = Array((slot == 0xd1 ? "SIDETONE_SETTING" : "TWS_ONE_SIDE_USE_NCASM_SETTING").utf8)
            let end = 5 + key.count
            guard p.starts(with: [0xd1, slot, 0, 1, UInt8(key.count)] + key),
                  p.count > end, p.count == end + 1 + Int(p[end]) else {
                identifiedSwitches.remove(slot)
                if slot == 0xd1 { sidetone = nil } else { singleEarbud = nil }
                return false
            }
            identifiedSwitches.insert(slot)
        case (0xd7, _), (0xd9, _):
            guard identifiedSwitches.contains(p[1]), p.count == 4, p[2] == 0, p[3] <= 1 else { return false }
            if p[1] == 0xd1 { sidetone = p[3] == 0 } else { singleEarbud = p[3] == 0 }
        case (_, 13):
            return audio.contains(0xfd) && quickAccess.update(p)
        case (_, 3):
            return audio.contains(0xf3) && touch.update(p)
        default: return false
        }
        return true
    }

    func write(_ change: EarbudChange) -> EarbudWrite? {
        switch change {
        case .priority(let value):
            guard priorityEnabled, let priority, priority != value, priorities.contains(value) else { return nil }
            return EarbudWrite([0xe8, 5, value, 1])
        case .powerOff(let value):
            guard let powerOff, powerOff != value, powerOptions.contains(value), let savedTimer else { return nil }
            return EarbudWrite([0x28, 5, value, savedTimer])
        case .headGestures(let value):
            guard let headGestures, headGestures != value else { return nil }
            return EarbudWrite([0xf8, 0x0f, value ? 0 : 1])
        case .sidetone(let value):
            guard identifiedSwitches.contains(0xd1), let sidetone, sidetone != value else { return nil }
            return EarbudWrite([0xd8, 0xd1, 0, value ? 0 : 1])
        case .singleEarbud(let value):
            guard identifiedSwitches.contains(0xd4), let singleEarbud, singleEarbud != value else { return nil }
            return EarbudWrite([0xd8, 0xd4, 0, value ? 0 : 1])
        case .batteryCare(let value):
            guard careAvailable, chargeLimit != nil, let batteryCare, batteryCare != value else { return nil }
            return EarbudWrite([0x28, 1, value ? 0 : 1], on: .peripherals)
        case .autoPowerSave(let value):
            guard savingThreshold != nil, let autoPowerSave, autoPowerSave != value else { return nil }
            // Change the preference only. Do not force an active effect off.
            return EarbudWrite([0x28, 11, value ? 0 : 1, 0])
        case .guidance(let value):
            guard canToggleGuidance, let guidance, guidance != value else { return nil }
            return EarbudWrite([0x48, 1, value ? 0 : 1], on: .peripherals)
        case .guidanceVolume(let value):
            guard guidance == true, let guidanceVolume, guidanceVolume != value,
                  (-2...2).contains(value) else { return nil }
            // Disable the optional sample sound. This is independent of media volume.
            return EarbudWrite([0x48, 0x20, UInt8(bitPattern: value), 1], on: .peripherals)
        case .microphoneGesture(let value):
            guard let microphoneGesture, let muteTone, value != microphoneGesture else { return nil }
            return EarbudWrite([0xf8, 11, value ? 0 : 1, muteTone ? 0 : 1], on: .peripherals)
        case .muteTone(let value):
            guard microphoneGesture == true, let muteTone, value != muteTone else { return nil }
            return EarbudWrite([0xf8, 11, 0, value ? 0 : 1], on: .peripherals)
        case .quickLayout(let side, let layout):
            guard let preset = touch.active(side), preset.id == 0x35, touch.enabled[side],
                  [UInt8(1), 2].allSatisfy({ action in
                      preset.gestures.contains { $0.id == action && $0.defaultFunction == 0x42 + action && $0.choices.isEmpty }
                  }), let command = quickAccess.rearrange(layout) else { return nil }
            return EarbudWrite(command)
        case .quickAccess(let side, let action, let service):
            guard (1...2).contains(action), let preset = touch.active(side), preset.id == 0x35, touch.enabled[side],
                  preset.gestures.contains(where: { $0.id == action && $0.defaultFunction == 0x42 + action && $0.choices.isEmpty }),
                  let command = quickAccess.assign(service, action: action) else { return nil }
            return EarbudWrite(command)
        case .preset(let side, let value):
            guard let command = touch.select(value, side: side) else { return nil }
            return EarbudWrite(command)
        case .gesture(let side, let preset, let action, let value):
            guard let command = touch.assign(value, side: side, preset: preset, gesture: action) else { return nil }
            return EarbudWrite(command)
        }
    }
}
