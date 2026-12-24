// Recorded WF-1000XM6 responses. Keep this test independent of Bluetooth and playback.
func testEarbudSettings() {
    var state = EarbudSettings()
    precondition(state.queries(on: .audio).isEmpty && state.queries(on: .peripherals).isEmpty)
    precondition(!state.update([0xf7, 0x0f, 1], on: .audio))
    precondition(state.write(.priority(1)) == nil && state.write(.guidance(true)) == nil)
    precondition(!state.update([0xf1, 11, 0], on: .peripherals))
    precondition(!state.update([0xf7, 13, 2, 1, 0], on: .audio))
    state.configure([0xe7, 0x25, 0xff, 0xd1, 0xf3, 0xfd], on: .audio)
    state.configure([0x42, 0xf9], on: .peripherals)
    precondition(state.queries(on: .audio) == [
        [0xe0, 5], [0xe2, 5], [0xe6, 5], [0x20, 5], [0x26, 5], [0xf6, 15],
        [0xd0, 0xd1, 1], [0xf0, 13], [0xf6, 13], [0xf0, 3], [0xf2, 3], [0xf6, 3], [0xfa, 3]
    ])
    precondition(state.queries(on: .peripherals) == [[0xf0, 11], [0xf6, 11], [0x40, 1], [0x46, 1], [0x46, 32]])

    func read(_ packet: [UInt8], on table: SonyTable = .audio) {
        for end in packet.indices {
            precondition(!state.update(Array(packet.prefix(end)), on: table), "Accepted truncated response")
        }
        precondition(!state.update(packet, on: table == .audio ? .peripherals : .audio))
        precondition(state.update(packet, on: table))
    }

    func check(_ change: EarbudChange, _ command: [UInt8], _ response: [UInt8], on table: SonyTable = .audio) {
        guard let write = state.write(change) else { preconditionFailure("Missing write for \(command)") }
        precondition(write.table == table && write.command == command)
        precondition(write.query == [response[0] - 1, response[1]])
        precondition(!write.confirms(response, on: table == .audio ? .peripherals : .audio))
        var notification = response
        notification[0] += 2
        precondition(!write.confirms(notification, on: table))
        var wrong = response
        wrong[2] ^= 1
        precondition(!write.confirms(wrong, on: table))
        precondition(write.confirms(response, on: table))
        precondition(state.update(response, on: table))
        precondition(state.write(change) == nil)
    }

    read([0xe1, 5, 3, 0, 1, 2, 0])
    read([0xe7, 5, 0])
    precondition(state.write(.priority(2)) == nil)
    read([0xe3, 5, 0, 0])
    precondition(state.priorities == [0, 1, 2] && state.priority == 0 && state.priorityEnabled)
    precondition(state.write(.priority(3)) == nil && state.write(.priority(0)) == nil)
    check(.priority(1), [0xe8, 5, 1, 1], [0xe7, 5, 1])
    check(.priority(2), [0xe8, 5, 2, 1], [0xe7, 5, 2, 0])
    read([0xe5, 5, 1, 0])
    precondition(state.write(.priority(0)) == nil)

    read([0x21, 5, 2, 0x10, 0x11])
    read([0x27, 5, 0x10, 0])
    precondition(state.powerOptions == [0x10, 0x11] && state.write(.powerOff(4)) == nil)
    check(.powerOff(0x11), [0x28, 5, 0x11, 0], [0x27, 5, 0x11, 0])
    read([0x29, 5, 0x11, 2])
    check(.powerOff(0x10), [0x28, 5, 0x10, 2], [0x27, 5, 0x10, 2])
    read([0xf7, 15, 1])
    precondition(state.headGestures == false)
    check(.headGestures(true), [0xf8, 15, 0], [0xf7, 15, 0])
    precondition(!state.update([0xf9, 1, 1], on: .audio) && state.headGestures == true)

    let sidetone: [UInt8] = [
        0xd1, 0xd1, 0x00, 0x01, 0x10, 0x53, 0x49, 0x44, 0x45, 0x54, 0x4f, 0x4e, 0x45, 0x5f,
        0x53, 0x45, 0x54, 0x54, 0x49, 0x4e, 0x47, 0x18, 0x53, 0x49, 0x44, 0x45, 0x54, 0x4f,
        0x4e, 0x45, 0x5f, 0x53, 0x45, 0x54, 0x54, 0x49, 0x4e, 0x47, 0x5f, 0x53, 0x55, 0x4d,
        0x4d, 0x41, 0x52, 0x59
    ]
    var other = sidetone
    other[5] = 0
    precondition(!state.update(other, on: .audio))
    precondition(!state.update([0xd7, 0xd1, 0, 0], on: .audio))
    read(sidetone)
    precondition(!state.update([0xd7, 0xd2, 0, 0], on: .audio))
    read([0xd7, 0xd1, 0, 0])
    precondition(state.sidetone == true)
    check(.sidetone(false), [0xd8, 0xd1, 0, 1], [0xd7, 0xd1, 0, 1])
    precondition(!state.update(other, on: .audio) && state.write(.sidetone(true)) == nil)

    read([0x47, 1, 0, 11], on: .peripherals)
    precondition(state.guidance == true && state.language == 11 && state.write(.guidance(false)) == nil)
    read([0x41, 0x01, 0x03, 0x00, 0x00, 0x00, 0x01, 0x08, 0x01, 0x02, 0x03, 0x04, 0x0a, 0x0b,
        0x0f, 0xf0], on: .peripherals)
    read([0x47, 32, 0], on: .peripherals)
    precondition(state.guidanceVolume == 0 && state.write(.guidanceVolume(3)) == nil)
    check(.guidanceVolume(-2), [0x48, 32, 0xfe, 1], [0x47, 32, 0xfe], on: .peripherals)
    precondition(state.guidanceVolume == -2)
    check(.guidance(false), [0x48, 1, 1], [0x47, 1, 1, 11], on: .peripherals)
    precondition(state.write(.guidanceVolume(1)) == nil && state.language == 11)

    // Table 2 type 11 is distinct from power saving on table 1.
    precondition(!state.update([0xf7, 11, 1, 0], on: .peripherals))
    precondition(!state.update([0xf1, 11, 1], on: .peripherals))
    read([0xf1, 11, 0], on: .peripherals)
    read([0xf7, 11, 1, 0], on: .peripherals)
    precondition(state.microphoneGesture == false && state.muteTone == true)
    precondition(state.write(.muteTone(false)) == nil)
    precondition(!state.update([0xf7, 11, 0, 2], on: .peripherals))
    check(.microphoneGesture(true), [0xf8, 11, 0, 0], [0xf7, 11, 0, 0], on: .peripherals)
    check(.muteTone(false), [0xf8, 11, 0, 1], [0xf7, 11, 0, 1], on: .peripherals)
    check(.microphoneGesture(false), [0xf8, 11, 1, 1], [0xf7, 11, 1, 1], on: .peripherals)
    read([0xf9, 11, 0, 1], on: .peripherals)
    precondition(state.microphoneGesture == true && state.muteTone == false)

    let capability: [UInt8] = [
        0xf1, 0x03, 0x02, 0x00, 0x00, 0x35, 0x04, 0x35, 0x04, 0x01, 0x01, 0x43, 0x02, 0x44,
        0x22, 0x10, 0x03, 0x24, 0x00, 0x02, 0x04, 0x01, 0x02, 0x03, 0x04, 0x20, 0x04, 0x00,
        0x00, 0x20, 0x01, 0x3a, 0x02, 0x3b, 0x03, 0x24, 0x71, 0x00, 0x04, 0x00, 0x02, 0x07,
        0x02, 0x20, 0x21, 0x22, 0x23, 0x24, 0x00, 0x01, 0x23, 0x07, 0x02, 0x20, 0x21, 0x22,
        0x23, 0x24, 0x00, 0x02, 0x24, 0x07, 0x02, 0x20, 0x21, 0x22, 0x23, 0x24, 0x00, 0x22,
        0x10, 0x08, 0x02, 0x20, 0x21, 0x22, 0x23, 0x24, 0x10, 0x00, 0xff, 0x01, 0x00, 0x00,
        0x00, 0x01, 0x00, 0x20, 0x04, 0x35, 0x04, 0x01, 0x01, 0x43, 0x02, 0x44, 0x22, 0x10,
        0x03, 0x23, 0x00, 0x02, 0x04, 0x01, 0x02, 0x03, 0x04, 0x20, 0x04, 0x00, 0x00, 0x20,
        0x01, 0x3a, 0x02, 0x3b, 0x03, 0x23, 0x72, 0x00, 0x04, 0x00, 0x02, 0x07, 0x02, 0x20,
        0x21, 0x22, 0x23, 0x24, 0x00, 0x01, 0x23, 0x07, 0x02, 0x20, 0x21, 0x22, 0x23, 0x24,
        0x00, 0x02, 0x24, 0x07, 0x02, 0x20, 0x21, 0x22, 0x23, 0x24, 0x00, 0x22, 0x10, 0x08,
        0x02, 0x20, 0x21, 0x22, 0x23, 0x24, 0x10, 0x00, 0xff, 0x01, 0x00, 0x00, 0x00
    ]
    let assignments: [UInt8] = [
        0xfb, 0x03, 0x03, 0x35, 0x01, 0x00, 0x02, 0x71, 0x04, 0x00, 0x02, 0x01, 0x23, 0x02,
        0x24, 0x22, 0x10, 0x72, 0x04, 0x00, 0x02, 0x01, 0x23, 0x02, 0x24, 0x22, 0x10
    ]
    read(capability)
    read([0xf3, 3, 2, 0, 0])
    read([0xf7, 3, 2, 0x35, 0x20])
    read(assignments)

    // The XM6 reports two empty service lists and nonempty assignments.
    let keys: [UInt8] = [0xf1, 13, 0, 0, 2, 1, 0, 0, 2, 0, 0]
    let values: [UInt8] = [0xf7, 13, 2, 1, 0]
    precondition(!state.update(values, on: .audio))
    read(keys)
    precondition(state.write(.quickAccess(side: 0, action: 1, service: 1)) == nil)
    read(values)
    precondition(state.quickAccess.selection(1)?.slot.choices == [0, 1])
    precondition(state.quickAccess.selection(2)?.value == 0)
    let swap = state.write(.quickLayout(side: 0, layout: .swap))
    precondition(swap?.command == [0xf8, 13, 2, 0, 1])
    precondition(swap?.confirms([0xf7, 13, 2, 0, 1], on: .audio) == true)
    precondition(state.write(.quickLayout(side: 1, layout: .swap)) == nil)
    precondition(state.write(.quickLayout(side: 0, layout: .reset))?.command == [0xf8, 13, 2, 0, 0])
    precondition(!state.update(keys + [0], on: .audio))
    precondition(!state.update([0xf1, 13, 0, 0, 2, 1, 0, 0, 1, 0, 0], on: .audio))
    precondition(!state.update([0xf7, 13, 1, 0], on: .audio))
    precondition(state.write(.quickAccess(side: 0, action: 2, service: 2)) == nil)
    precondition(state.write(.quickAccess(side: 1, action: 2, service: 1)) == nil)
    precondition(state.write(.quickAccess(side: 0, action: 255, service: 1)) == nil)
    check(.quickAccess(side: 0, action: 2, service: 1), [0xf8, 13, 2, 1, 1], [0xf7, 13, 2, 1, 1])
    check(.quickAccess(side: 0, action: 1, service: 0), [0xf8, 13, 2, 0, 1], [0xf7, 13, 2, 0, 1])
    read([0xf9, 13, 2, 0, 0])
    precondition(state.quickAccess.selection(2)?.slot.choices == [0, 1])
    // A firmware that lists explicit options restricts each slot, even for known IDs.
    read([0xf1, 13, 0, 0, 2, 2, 0, 2, 0, 4, 1, 0, 2, 0, 3])
    precondition(!state.update(values, on: .audio))
    read([0xf7, 13, 2, 4, 3])
    precondition(state.write(.quickLayout(side: 0, layout: .swap)) == nil)
    state.rememberQuickAccess([7])
    precondition(state.write(.quickAccess(side: 0, action: 1, service: 7)) == nil)
    check(.quickAccess(side: 0, action: 2, service: 0), [0xf8, 13, 2, 0, 3], [0xf7, 13, 2, 0, 3])
    precondition(state.touch.presets[0].map(\.id) == [0x35, 0x20, 0x71, 0xff])
    precondition(state.touch.presets[1].map(\.id) == [0x35, 0x20, 0x72, 0xff])
    precondition(state.touch.active(0)?.gestures.map(\.id) == [0, 1, 2, 3, 0x22])
    precondition(state.touch.active(1)?.gestures.first?.defaultFunction == 0x20)
    precondition(state.write(.preset(side: -1, value: 0)) == nil)
    precondition(state.write(.preset(side: 0, value: 0x72)) == nil)
    precondition(state.write(.gesture(side: 0, preset: 0x35, action: 1, value: 2)) == nil)
    precondition(state.write(.gesture(side: 0, preset: 0x71, action: 0, value: 0)) == nil)
    var duplicate = assignments
    duplicate[7] = 0x35
    precondition(!state.update(duplicate, on: .audio))
    var badChoice = assignments
    badChoice[6] = 0x20
    precondition(!state.update(badChoice, on: .audio))
    var badCapability = capability
    badCapability[85] = 0
    precondition(!state.update(badCapability, on: .audio))
    precondition(!state.update(assignments + [0], on: .audio))
    precondition(!state.update(capability + [0], on: .audio))
    check(.preset(side: 1, value: 0x72), [0xf8, 3, 2, 0x35, 0x72], [0xf7, 3, 2, 0x35, 0x72])
    precondition(state.write(.gesture(side: 1, preset: 0x72, action: 1, value: 0x10)) == nil)
    var edited = assignments
    edited[20] = 0x20
    var command = edited
    command[0] = 0xfc
    check(.gesture(side: 1, preset: 0x72, action: 0, value: 0x20), command, edited)
    let gesture = state.touch.active(1)!.gestures.first!
    precondition(state.touch.function(for: gesture, in: 0x72) == 0x20)
    precondition(state.touch.function(for: gesture, in: 0x71) == 2)
    edited[6] = 1
    command[6] = 1
    check(.gesture(side: 0, preset: 0x35, action: 0, value: 1), command, edited)
    check(.preset(side: 0, value: 0x71), [0xf8, 3, 2, 0x71, 0x72], [0xf7, 3, 2, 0x71, 0x72])
    edited[16] = 0
    command[16] = 0
    check(.gesture(side: 0, preset: 0x71, action: 0x22, value: 0), command, edited)
    read([0xf5, 3, 2, 0, 1])
    precondition(state.write(.preset(side: 1, value: 0xff)) == nil)
    precondition(state.write(.gesture(side: 1, preset: 0x72, action: 0, value: 0)) == nil)
    state.startRefresh()
    precondition(state.muteTone == nil && state.microphoneGesture == nil && state.quickAccess.selection(1) == nil)
    precondition(state.write(.microphoneGesture(true)) == nil)
    read(keys)
    read([0xf7, 13, 2, 0, 0])
    state.rememberQuickAccess([1])
    precondition(state.quickAccess.selection(1)?.slot.choices == [0, 1])
    precondition(state.touch.active(0) == nil && state.headGestures == nil && state.guidance == nil)
    precondition(!state.queries(on: .audio).isEmpty && !state.queries(on: .peripherals).isEmpty)
    read([0x47, 1, 0, 11], on: .peripherals)
    state.configure([0xff], on: .audio)
    precondition(state.guidance == true && state.queries(on: .audio) == [[0xf6, 15]])
    precondition(!state.update(capability, on: .audio))
}
