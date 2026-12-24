// MDR v2 ASSIGNABLE_SETTING, table 1, type 3. Presets and gestures are
// separate lists. The extended parameter contains *all* editable presets,
// including ones that aren't currently selected on either earbud.
struct SonyTouch {
    struct Gesture: Identifiable, Equatable {
        let id: UInt8
        let defaultFunction: UInt8
        let choices: [UInt8]
    }

    struct Preset: Identifiable {
        let id: UInt8
        let gestures: [Gesture]
    }

    private(set) var presets: [[Preset]] = []
    private(set) var enabled = [false, false]
    private(set) var selection: [UInt8] = []
    private var assignments: [UInt8] = []
    private var offsets: [UInt8: [UInt8: Int]] = [:]

    func active(_ side: Int) -> Preset? {
        guard selection.indices.contains(side), presets.indices.contains(side) else { return nil }
        return presets[side].first { $0.id == selection[side] }
    }

    func function(for gesture: Gesture, in preset: UInt8) -> UInt8? {
        if gesture.choices.isEmpty { return gesture.defaultFunction }
        guard let index = offsets[preset]?[gesture.id] else { return nil }
        return assignments[index]
    }

    func select(_ value: UInt8, side: Int) -> [UInt8]? {
        guard let current = active(side), enabled[side], current.id != value,
              presets[side].contains(where: { $0.id == value }) else { return nil }
        var updated = selection
        updated[side] = value
        return [0xf8, 3, 2] + updated
    }

    func assign(_ value: UInt8, side: Int, preset: UInt8, gesture: UInt8) -> [UInt8]? {
        guard let current = active(side), current.id == preset, enabled[side],
              let action = current.gestures.first(where: { $0.id == gesture }),
              action.choices.contains(value), let index = offsets[preset]?[gesture],
              assignments[index] != value else { return nil }
        var updated = assignments
        updated[index] = value
        return [0xfc, 3] + updated
    }

    mutating func update(_ p: [UInt8]) -> Bool {
        guard p.count >= 3, p[1] == 3 else { return false }
        switch p[0] {
        case 0xf1:
            guard let parsed = Self.capabilities(p.dropFirst(2)) else { return false }
            self = SonyTouch()
            presets = parsed
        case 0xf3, 0xf5:
            guard p.count == 5, p[2] == 2, p[3] <= 1, p[4] <= 1 else { return false }
            enabled = [p[3] == 0, p[4] == 0]
        case 0xf7, 0xf9:
            guard p.count == 5, p[2] == 2, presets.count == 2,
                  presets.indices.allSatisfy({ side in presets[side].contains { $0.id == p[3 + side] } })
            else { return false }
            selection = Array(p.suffix(2))
        case 0xfb, 0xfd:
            guard let positions = parseAssignments(Array(p.dropFirst(2))) else { return false }
            assignments = Array(p.dropFirst(2))
            offsets = positions
        default: return false
        }
        return true
    }

    private static func capabilities(_ payload: ArraySlice<UInt8>) -> [[Preset]]? {
        var data = payload
        guard data.popFirst() == 2 else { return nil }
        var sides = [[Preset]]()
        for side: UInt8 in [0, 1] {
            guard data.popFirst() == side, data.popFirst() == 0, let initial = data.popFirst(),
                  let count = data.popFirst(), count > 0 else { return nil }
            var list = [Preset]()
            for _ in 0..<count {
                // Both counts precede the fixed pairs and variable-length choices.
                guard let id = data.popFirst(), !list.contains(where: { $0.id == id }),
                      let fixed = data.popFirst(), let editable = data.popFirst() else { return nil }
                var actions = [Gesture]()
                for i in 0..<(Int(fixed) + Int(editable)) {
                    guard let action = data.popFirst(), !actions.contains(where: { $0.id == action }),
                          let value = data.popFirst() else { return nil }
                    var choices = [UInt8]()
                    if i >= fixed {
                        guard let size = data.popFirst(), size > 0, data.count >= size else { return nil }
                        choices = Array(data.prefix(Int(size)))
                        guard choices.contains(value), Set(choices).count == choices.count else { return nil }
                        data = data.dropFirst(Int(size))
                    }
                    actions.append(Gesture(id: action, defaultFunction: value, choices: choices))
                }
                list.append(Preset(id: id, gestures: actions.sorted { $0.id < $1.id }))
            }
            guard list.contains(where: { $0.id == initial }) else { return nil }
            sides.append(list)
        }
        return data.isEmpty ? sides : nil
    }

    // Index a complete, validated response so an edit changes exactly one byte.
    // A shared preset has one assignment even if both sides use it.
    private func parseAssignments(_ payload: [UInt8]) -> [UInt8: [UInt8: Int]]? {
        var expected = [UInt8: [Gesture]]()
        for preset in presets.joined() {
            let editable = preset.gestures.filter { !$0.choices.isEmpty }
            guard !editable.isEmpty else { continue }
            if let shared = expected[preset.id], shared != editable { return nil }
            expected[preset.id] = editable
        }
        var data = payload[...]
        guard !expected.isEmpty, data.popFirst() == UInt8(exactly: expected.count) else { return nil }
        var result = [UInt8: [UInt8: Int]]()
        while let id = data.popFirst() {
            guard let gestures = expected.removeValue(forKey: id), let size = data.popFirst(),
                  size == gestures.count else { return nil }
            var positions = [UInt8: Int]()
            for _ in 0..<size {
                guard let action = data.popFirst(), positions[action] == nil,
                      let gesture = gestures.first(where: { $0.id == action }),
                      let value = data.popFirst(), gesture.choices.contains(value) else { return nil }
                positions[action] = data.startIndex - 1
            }
            result[id] = positions
        }
        return expected.isEmpty ? result : nil
    }
}

// QUICK_ACCESS, table 1, type 13. The two service IDs are shared by the
// left and right sensors. Sony expects both values in capability order.
struct SonyQuickAccess {
    struct Slot {
        let action: UInt8
        let initial: UInt8
        let choices: [UInt8]
    }

    private var slots = [Slot]()
    private var services = [UInt8]()
    private(set) var observed = Set<UInt8>()

    mutating func remember(_ identifiers: [UInt8]) {
        observed.formUnion(identifiers)
    }

    // The XM6 returns zero choices for both taps even with a service
    // assigned. Only offer defaults and values previously read from this pair.
    private func options(_ slot: Slot) -> [UInt8] {
        if slot.choices.isEmpty { return observed.union([slot.initial]).sorted() }
        return slot.choices
    }

    func selection(_ action: UInt8) -> (slot: Slot, value: UInt8)? {
        guard let index = slots.firstIndex(where: { $0.action == action }),
              services.indices.contains(index) else { return nil }
        let slot = slots[index]
        return (Slot(action: action, initial: slot.initial, choices: options(slot)), services[index])
    }

    mutating func update(_ packet: [UInt8]) -> Bool {
        guard packet.count >= 3, packet[1] == 13 else { return false }
        switch packet[0] {
        case 0xf1:
            // Shared L/R touch key. Only expose the known double and triple taps.
            guard packet.starts(with: [0xf1, 13, 0, 0, 2]) else { return false }
            var data = packet.dropFirst(5)
            var parsed = [Slot]()
            for _ in 0..<2 {
                guard let action = data.popFirst(), [1, 2].contains(action),
                      !parsed.contains(where: { $0.action == action }),
                      let initial = data.popFirst(), let count = data.popFirst(),
                      data.count >= count else { return false }
                let choices = Array(data.prefix(Int(count)))
                guard Set(choices).count == choices.count else { return false }
                parsed.append(Slot(action: action, initial: initial, choices: choices))
                data = data.dropFirst(Int(count))
            }
            guard data.isEmpty else { return false }
            slots = parsed
            services = []
        case 0xf7, 0xf9:
            guard !slots.isEmpty, packet[2] == slots.count, packet.count == slots.count + 3,
                  zip(slots, packet.dropFirst(3)).allSatisfy({ $0.choices.isEmpty || $0.choices.contains($1) })
            else { return false }
            services = Array(packet.dropFirst(3))
            remember(services)
        default: return false
        }
        return true
    }

    enum Layout { case swap, reset }

    func rearrange(_ layout: Layout) -> [UInt8]? {
        guard slots.count == 2, services.count == 2 else { return nil }
        let values = layout == .swap ? Array(services.reversed()) : slots.map(\.initial)
        guard services != values, zip(slots, values).allSatisfy({ options($0).contains($1) }) else { return nil }
        return [0xf8, 13, 2] + values
    }

    func assign(_ service: UInt8, action: UInt8) -> [UInt8]? {
        guard let index = slots.firstIndex(where: { $0.action == action }),
              services.indices.contains(index), services[index] != service,
              options(slots[index]).contains(service) else { return nil }
        var updated = services
        updated[index] = service
        return [0xf8, 13, UInt8(updated.count)] + updated
    }
}
