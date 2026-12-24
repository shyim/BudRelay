import CoreBluetooth
import CoreAudio
import ServiceManagement
import Combine
import Foundation

func queriesForFixture(_ packet: [UInt8]) -> [[UInt8]] {
    SonySettings.queries(for: SonyTable.functions(in: packet) ?? [])
}

// Deterministic tests using advertisement and control data seen on a WF-1000XM6.
// Do not start a scanner, connect to headphones or change system volume here.
func testDiscovery() {
    precondition(FastPairManager.scanOptions[CBCentralManagerScanOptionSolicitedServiceUUIDsKey] == nil)
    precondition(FastPairManager.scanOptions[CBCentralManagerScanOptionAllowDuplicatesKey] == true)

    let id = UUID()
    let model = [CBAdvertisementDataServiceDataKey: [
        CBUUID(string: "FE2C"): Data([0, 0x37, 0xe5, 0xc6, 0x6a, 0x18, 2])
    ]]
    let swiftPair = [CBAdvertisementDataManufacturerDataKey:
        Data([6, 0, 3, 2, 0x80, 4, 0x44, 0x24]) + Data("WF-1000XM6\0".utf8)]
    let service = [CBAdvertisementDataServiceUUIDsKey: [CBUUID(string: "FE2C")]]
    var scan = ScanResults()
    precondition(scan.observe(id: id, peripheralName: nil, advertisement: swiftPair) == nil)
    let device = scan.observe(id: id, peripheralName: nil, advertisement: service)
    precondition(device?.name == "WF-1000XM6" && device?.icon == "airpods")
    precondition(scan.observe(id: id, peripheralName: nil, advertisement: model) == device)
    let second = scan.observe(id: UUID(), peripheralName: nil, advertisement: model)
    precondition(second?.name == device?.name && second?.id != device?.id)
    let other = UUID()
    let unrelated = [CBAdvertisementDataManufacturerDataKey: Data([0xe0, 0x00])]
    precondition(scan.observe(id: other, peripheralName: "Pixel", advertisement: unrelated) == nil)
    let short = [CBAdvertisementDataServiceDataKey: [CBUUID(string: "FE2C"): Data([0])]]
    precondition(scan.observe(id: other, peripheralName: nil, advertisement: short) == nil)
    precondition(scan.observe(id: other, peripheralName: "Headset", advertisement: service)?.name == "Headset")
    let name = [CBAdvertisementDataLocalNameKey: "New name"]
    precondition(scan.observe(id: other, peripheralName: nil, advertisement: name)?.name == "New name")
}

func testFraming() {
    let ack = SonyFrame(type: 1, sequence: 1, payload: [])
    precondition(ack.encoded == [0x3e, 1, 1, 0, 0, 0, 0, 2, 0x3c])
    let data = SonyFrame(type: 0x0c, sequence: 0, payload: Array(UInt8.min...UInt8.max))
    var decoder = SonyFrame.Decoder()
    var badSum = ack.encoded
    badSum[7] ^= 1
    var badLength = ack.encoded
    badLength[6] = 1
    badLength[7] = 3
    let garbage: [UInt8] = [0x3e, 0x3d, 0x20, 0x3c, 0x3e, 0x3d]
    let stream = badSum + badLength + garbage + data.encoded + ack.encoded
    precondition(stream.compactMap { decoder.consume($0) } == [data, ack])
}

func testControls() {
    let support: [UInt8] = [7, 0, 3, 0x29, 0xff, 0x57, 0x13, 0x6d, 0x0b]
    precondition(queriesForFixture(support) == [[0x66, 0x19], [0x50, 4], [0x56, 4], [0x22, 9]])
    precondition(queriesForFixture(Array(support.dropLast())).isEmpty)
    precondition(queriesForFixture([7, 0, 1, 0x24, 0x57]).isEmpty)
    var state = SonySettings()
    precondition(state.command(for: .off) == nil && state.command(forPreset: 0) == nil)
    state.update([0x67, 0x19, 1, 0, 1, 1, 17, 1, 2])
    precondition(state.mode == .off)
    precondition(state.command(for: .noiseCancellation) == [0x68, 0x19, 1, 1, 0, 1, 17, 1, 2])
    precondition(state.mode == .off)
    state.update([0x69, 0x19, 1, 1, 0, 0, 20, 0, 0])
    precondition(state.mode == .noiseCancellation)
    precondition(state.command(for: .transparency) == [0x68, 0x19, 1, 1, 1, 0, 20, 0, 0])
    state.update([0x67, 0x19, 1, 1, 1, 0, 20, 0, 0])
    state.update([0x67, 0x19, 1, 0])
    precondition(state.mode == .transparency)
    let capabilities: [UInt8] = [0x51, 4, 10, 13, 9, 0, 0, 0x30, 0, 0x31, 0, 0x32, 0,
                                 0x33, 0, 0x20, 0, 0xa0, 0, 0xa1, 0, 0xa2, 0]
    precondition(EQPreset.parse(Array(capabilities.dropLast())) == nil)
    state.update(capabilities)
    precondition(state.presets.count == 9 && state.presets[2].name == "Clear")
    state.update([0x57, 4, 0, 10] + [UInt8](repeating: 6, count: 10))
    precondition(state.command(forPreset: 0xa1) == [0x58, 4, 0xa1, 0])
    precondition(state.command(forPreset: 0xff) == nil)
    state.update([0x59, 4, 0x31, 0])
    state.update([0x57, 4, 0x30, 10])
    precondition(state.preset == 0x31)
    state.update([0x23, 9, 65, 0, 68, 0, 100, 100])
    precondition(state.batteries.left.level == 65 && state.batteries.right.level == 68)
    state.update([0x25, 9, 0xff, 0, 0, 0])
    precondition(state.batteries.left.level == nil && state.batteries.right.level == 0)
    state.update([0x57, 4, 0x30, 10, 0, 1, 2, 3, 4, 5, 6, 8, 10, 12])
    precondition(state.equalizerBands == [-6, -5, -4, -3, -2, -1, 0, 2, 4, 6])
    state.update([0x59, 4, 0x31, 0])
    precondition(state.equalizerBands.isEmpty)
}

func testCaseBattery() {
    precondition(queriesForFixture([7, 0, 2, 0x29, 0xff, 0x2a, 0xff]) == [[0x22, 9], [0x22, 10]])
    precondition(queriesForFixture([7, 0, 1, 0x22, 0xff]) == [[0x22, 2]])
    precondition(queriesForFixture([7, 0, 2, 0x22, 0xff, 0x2a, 0xff]) == [[0x22, 10]])
    var state = SonySettings()
    state.update([0x23, 9, 65, 0, 66, 0, 100, 100])
    precondition(state.batteries.chargingCase.level == nil)
    precondition(state.update([0x23, 10, 100, 0, 30]) && state.batteries.chargingCase.level == 100)
    precondition(!state.update([0x23, 10, 75, 0]) && state.batteries.chargingCase.level == 100)
    precondition(state.update([0x25, 10, 63, 1, 30]) && state.batteries.chargingCase.level == 63)
    precondition(state.batteries.left.level == 65 && state.batteries.right.level == 66)
    precondition(state.update([0x25, 10, 0xff, 0, 30]) && state.batteries.chargingCase.level == nil)
    precondition(state.update([0x23, 2, 0, 0]) && state.batteries.chargingCase.level == 0)
    precondition(state.update([0x25, 2, 95, 0]) && state.batteries.chargingCase.level == 95)
}

func testMicrophoneMatching() {
    let output = BluetoothOutput(id: 5, uid: "02-00-00-00-00-11:output", name: "WF-1000XM6")
    let input = BluetoothOutput(id: 6, uid: "02-00-00-00-00-11:input", name: "WF-1000XM6")
    precondition(output.matchesMicrophone(input))
    precondition(!output.matchesMicrophone(BluetoothOutput(id: 6, uid: "02-00-00-00-00-12:input", name: input.name)))
    precondition(!output.matchesMicrophone(BluetoothOutput(id: 5, uid: "BuiltIn", name: input.name)))
    precondition(!output.matchesMicrophone(BluetoothOutput(id: 6, uid: input.uid, name: "Other Mic")))
    precondition(!output.matchesMicrophone(BluetoothOutput(id: 6, uid: output.uid, name: input.name)))
    precondition(!BluetoothOutput(id: 7, uid: "dev.btpipe.output.device", name: input.name).matchesMicrophone(input))
}

func testMultipoint() {
    // Same layout as the WF-1000XM6 on 2.0.5, with synthetic names and addresses.
    let mac = "02:00:00:00:00:01"
    let phone = "02:00:00:00:00:02"
    let old = "02:00:00:00:00:03"
    func entry(_ address: String, _ slot: UInt8, _ name: String, _ deviceClass: [UInt8]) -> [UInt8] {
        var p = Array(address.utf8)
        p.append(slot)
        p += deviceClass
        p.append(UInt8(name.utf8.count))
        return p + name.utf8
    }
    let laptop = entry(mac, 2, "Laptop", [0x38, 1, 0x0c])
    let mobile = entry(phone, 1, "電話", [0x5a, 0x42, 0x0c])
    let inactive = entry(old, 0, "Old", [255, 255, 255])
    let list: [UInt8] = [0x37, 2, 3] + laptop + mobile + inactive + [2]
    var state = SonyMultipoint()
    let functions: [UInt8] = [7, 0, 2, 0x33, 5, 0x31, 255]
    precondition(SonyTable.functions(in: functions) == [0x33, 0x31])
    precondition(queriesForFixture(functions).isEmpty)
    precondition(queriesForFixture([7, 0, 1, 0xd2, 0xff]) == [[0xd0, 0xd2, 1]])
    precondition(!state.updateList(list) && !state.available && state.settingCommand(true) == nil)
    let off: [UInt8] = [0xd7, 0xd2, 0, 1]
    precondition(!state.identifySetting([0xd1, 0xd2, 0, 1, 4] + Array("TEST".utf8)))
    precondition(!state.updateSetting(off))
    precondition(state.identifySetting([0xd1, 0xd2, 0, 1, 18] + Array("MULTIPOINT_SETTING".utf8)))
    precondition(state.updateSetting(off) && state.enabled == false)
    precondition(state.macAction(local: nil) == .ready)
    precondition(state.settingCommand(true) == [0xd8, 0xd2, 0, 0] && state.listQuery == nil)
    precondition(state.updateSetting([0xd9, 0xd2, 0, 0]) && state.settingCommand(true) == nil)
    state.configure([0x33])
    precondition(state.listQuery == [0x36, 2])
    precondition(state.updateList(list) && state.switchCommand(to: phone) == nil)
    precondition(state.macAction(local: mac) == .ready)
    precondition(state.macAction(local: phone) == .unsupported)
    precondition(state.macAction(local: nil) == .unavailable)
    precondition(state.macAction(local: old) == .unavailable)
    state.configure(SonyTable.functions(in: functions)!)
    precondition(state.updateList(list))
    precondition(state.sources?.map(\.name) == ["電話", "Laptop"])
    precondition(state.sources?.map(\.deviceClass) == [2, 1])
    precondition(state.activeID == mac && state.switchCommand(to: mac) == nil)
    precondition(state.macAction(local: phone) == .select(phone))
    var request = state
    precondition(request.updateList(Array(list.dropLast()) + [1]))
    precondition(request.macAction(local: mac) == .select(mac))
    precondition(request.switchCommand(to: mac) == [0x3c, 1] + mac.utf8)
    precondition(request.updateList(list) && request.macAction(local: mac) == .ready)
    precondition(request.updateList([0x37, 2, 1] + laptop + [0]))
    precondition(request.macAction(local: mac) == .ready && request.macAction(local: phone) == .unavailable)
    precondition(state.activeSource?.id == mac && state.otherSource?.id == phone)
    precondition(state.switchCommand(to: old) == nil && state.switchCommand(to: "other") == nil)
    // The XM6 reports eight saved pairings and two Bluetooth links.
    precondition(state.paired.count == 3 && state.paired.last?.id == old)
    precondition(state.connectionCommand(.disconnect, id: phone, local: mac) == nil)
    precondition(!state.updateCapacity([0x31, 2, 8, 2]))
    precondition(!state.updateCapacity([0x31, 0, 8, 2, 0]))
    precondition(state.updateCapacity([0x31, 2, 8, 2, 0]))
    precondition(state.capacity == 8 && state.connectionLimit == 2)
    precondition(state.connectionCommand(.disconnect, id: phone, local: mac) == [0x3c, 2, 0] + phone.utf8)
    precondition(state.connectionCommand(.disconnect, id: mac, local: mac) == nil)
    precondition(state.connectionCommand(.disconnect, id: phone, local: nil) == nil)
    precondition(state.connectionCommand(.connect, id: old, local: mac) == nil)
    var six = state
    var fullList: [UInt8] = [0x37, 2, 6] + laptop + mobile + inactive
    for n in 4...6 {
        fullList += entry("02:00:00:00:00:0\(n)", 0, "Saved \(n)", [0, 0, 0])
    }
    precondition(six.updateList(fullList + [2]) && six.paired.count == 6 && six.sources?.count == 2)
    for device in six.paired where device.slot == 0 {
        precondition(six.connectionCommand(.connect, id: device.id, local: mac) == nil)
        precondition(six.connectionCommand(.disconnect, id: device.id, local: mac) == nil)
    }
    var one = state
    precondition(one.updateList([0x37, 2, 2] + laptop + inactive + [0]))
    precondition(one.activeID == nil && one.paired.count == 2 && one.sources?.count == 1)
    precondition(one.connectionCommand(.connect, id: old, local: mac) == [0x3c, 2, 1] + old.utf8)
    precondition(one.connectionCommand(.connect, id: phone, local: mac) == nil)
    precondition(one.connectionCommand(.disconnect, id: old, local: mac) == nil)
    precondition(!one.confirmed(.connect, id: old) && one.confirmed(.disconnect, id: old))
    precondition(!one.confirmed(.disconnect, id: phone))
    precondition(one.updateSetting(off) && one.paired.isEmpty && one.capacity == nil)
    precondition(state.settingCommand(false) == [0xd8, 0xd2, 0, 1])
    precondition(one.settingCommand(false) == nil && one.listQuery == nil)
    precondition(!one.updateList(list) && !one.updateCapacity([0x31, 2, 8, 2, 0]))
    precondition(one.activeID == nil && one.sources == nil && one.switchCommand(to: phone) == nil)
    precondition(!one.identifySetting([0xd1, 0xd2, 0, 1, 4] + Array("TEST".utf8)))
    precondition(one.settingCommand(true) == nil && !one.updateSetting(off))
    let transition = SourceSwitch(state: state, destination: phone)!
    precondition(!transition.canUndo(in: state))
    let command = state.switchCommand(to: phone)!
    precondition(command == [0x3c, 1] + phone.utf8)
    // The command byte itself needs escaping on the wire.
    let frame = SonyFrame(type: SonyTable.peripherals.rawValue, sequence: 0, payload: command)
    var decoder = SonyFrame.Decoder()
    precondition(frame.encoded.compactMap { decoder.consume($0) } == [frame])
    let rejected: [UInt8] = [0x3d, 1, 2] + phone.utf8
    precondition(SonyMultipoint.switchFailure(rejected, target: phone) != nil)
    precondition(SonyMultipoint.switchFailure(rejected, target: mac) == nil)
    precondition(SonyMultipoint.switchFailure([0x3d, 1, 0] + phone.utf8, target: phone) == nil)
    for length in 0..<list.count { precondition(!state.updateList(Array(list.prefix(length)))) }
    precondition(!state.updateList(list + [1]))
    precondition(!state.updateList([0x37, 2, 2] + laptop + laptop + [2]))
    var badAddress = list
    badAddress[3] = 0
    precondition(!state.updateList(badAddress) && state.activeID == mac)
    var switched = list
    switched[0] = 0x39
    switched[switched.count - 1] = 1
    precondition(state.updateList(switched) && state.activeID == phone)
    precondition(transition.canUndo(in: state))
    precondition(state.otherSource?.id == mac)
    // A return while the original card is visible should dismiss it. Once
    // that card expires, the same switch should be eligible for a new card.
    let returning = SourceSwitch(state: state, destination: mac)!
    precondition(returning.reverses(transition) && transition.reverses(returning))
    precondition(!returning.reverses(nil) && !transition.reverses(transition))
    var onMac = state
    precondition(onMac.updateList(list))
    testPlaybackAutomation(onPhone: state, onMac: onMac, local: mac, phone: phone, replacement: inactive)
    testSwitchPreferences(onPhone: state, onMac: onMac, single: request, local: mac)
    // A duplicate notification leaves the existing switch actionable.
    precondition(state.updateList(switched) && transition.canUndo(in: state))
    for code: UInt8 in [0x39, 0x37] {
        var restored = state
        var reply = list
        reply[0] = code
        precondition(restored.updateList(reply) && !transition.canUndo(in: restored))
        precondition(returning.canUndo(in: restored))
    }
    precondition(state.switchCommand(to: mac) == [0x3c, 1] + mac.utf8)
    precondition(state.updateList([0x39, 2, 1] + laptop + [0]))
    precondition(state.activeID == nil && state.otherSource == nil && state.switchCommand(to: phone) == nil)
    precondition(!transition.canUndo(in: state))
    state.configure([0x30, 0x31])
    precondition(state.sources == nil && state.listQuery == [0x36, 0])
    precondition(state.updateList([0x37, 0, 1] + entry(mac, 1, "Old format", []) + [1]))
    precondition(state.activeID == mac && state.sources?.first?.deviceClass == nil)
    precondition(state.updateSetting(off) && state.sources == nil && !state.updateList(list))
}

// No run loop is started. All pending Bluetooth opens are cancelled by this test.
func testSharedControls() {
    let first = BluetoothOutput(id: 1, uid: "test-1", name: "WF-1000XM6")
    let second = BluetoothOutput(id: 2, uid: "test-2", name: "WF-1000XM6")
    let controls = SonyControls()
    controls.observe(first, from: .menu)
    controls.observe(first, from: .window)
    controls.observe(nil, from: .menu)
    precondition(controls.output == first)
    controls.observe(first, from: .menu)
    controls.observe(nil, from: .window)
    precondition(controls.output == first)
    controls.observe(second, from: .menu)
    precondition(controls.output == second)
    controls.observe(nil, from: .menu)
    precondition(controls.output == nil)
}

func testBatteries() {
    var state = SonySettings()
    state.update([0x23, 9, 18, 1, 20, 0, 100, 100])
    state.update([0x25, 10, 15, 1, 30])
    precondition(state.batteries.left.charging && !state.batteries.right.charging && state.batteries.chargingCase.charging)
    var latch = LowBatteryAlerts()
    precondition(latch.update(state.batteries) == [.right])
    precondition(latch.update(state.batteries).isEmpty)
    state.update([0x25, 10, 15, 0, 30])
    precondition(latch.update(state.batteries) == [.chargingCase])
    state.update([0x25, 9, 0, 0, 0xff, 1])
    precondition(latch.update(state.batteries) == [.left])
    precondition(!state.batteries.right.charging && state.batteries.right.level == nil)
    state.update([0x25, 9, 25, 0, 26, 1])
    precondition(latch.update(state.batteries).isEmpty)
    state.update([0x25, 9, 19, 0, 20, 0])
    precondition(latch.update(state.batteries) == [.right])

    let account: [UInt8] = [0, 0x40, 1, 2, 3, 4, 0x21, 5, 6]
    let values: [UInt8] = [0x57, 0xc1, 0x7f]
    let data = Data(account + [0x33] + values)
    let report = BatteryAdvertisement(data)!
    precondition(report.show && report.batteries == Batteries(left: Battery(87), right: Battery(65, charging: true)))
    precondition(BatteryAdvertisement(Data(account + [0x34, 0xff, 0x80, 0xe4]))?.show == false)
    let unknown = Batteries.fastPair([0xff, 101, 0xe4])!
    precondition(unknown.left.level == nil && unknown.left.charging)
    precondition(unknown.right == Battery() && unknown.chargingCase == Battery(100, charging: true))
    for n in 0..<data.count { precondition(BatteryAdvertisement(data.prefix(n)) == nil) }
    precondition(BatteryAdvertisement(data + Data([0x33, 1, 2, 3])) == nil)
    precondition(BatteryAdvertisement(data + Data([0x21])) == nil)
    precondition(BatteryAdvertisement(Data([0, 0x37, 0xe5, 0xc6, 0x6a, 0x18, 2])) == nil)
}

func testLocator() {
    precondition(FastPairStream.ring(.left) == [4, 1, 0, 2, 2, 5])
    precondition(FastPairStream.ring(.right) == [4, 1, 0, 2, 1, 5])
    precondition(FastPairStream.ring(.both) == [4, 1, 0, 2, 3, 5])
    precondition(FastPairStream.stop == [4, 1, 0, 1, 0])
    let report: [UInt8] = [3, 6, 0, 1, 2, 3, 3, 0, 3, 87, 0xc1, 0x7f]
    let ack: [UInt8] = [0xff, 1, 0, 4, 4, 1, 2, 5]
    let nak: [UInt8] = [0xff, 2, 0, 4, 1, 4, 1, 0]
    let stream = report + ack + nak + FastPairStream.stop
    let expected: [FastPairStream.Event] = [.active(2), .battery(Batteries(left: Battery(87), right: Battery(65, charging: true))),
                                             .accepted(2), .rejected(1), .status([0])]
    for n in 0...stream.count {
        var decoder = FastPairStream()
        precondition(decoder.consume(Array(stream.prefix(n)))! + decoder.consume(Array(stream.dropFirst(n)))! == expected)
    }
    var decoder = FastPairStream()
    precondition(decoder.consume([3, 6, 0, 0, 4, 1, 0, 0, 0xff, 1, 0, 2, 4, 1, 3, 6, 0, 1, 4]) == [])
    precondition(decoder.consume([3, 6, 255, 255]) == nil)
    precondition(!EarbudTarget.both.available(mask: 2, batteries: Batteries(), bothRemoved: true))
    precondition(!EarbudTarget.right.available(mask: 1, batteries: Batteries(), bothRemoved: false))
    precondition(!EarbudTarget.left.available(mask: 2, batteries: Batteries(left: Battery(5, charging: true)), bothRemoved: nil))
    precondition(EarbudTarget.left.available(mask: 2, batteries: Batteries(), bothRemoved: nil))
    for target in EarbudTarget.allCases {
        let samples = LocatorTone.samples(for: target)
        precondition(samples.count == 2 * 5 * LocatorTone.rate)
        precondition(samples.allSatisfy { abs($0) <= 0.09 })
        let left = stride(from: 0, to: samples.count, by: 2).contains { samples[$0] != 0 }
        let right = stride(from: 1, to: samples.count, by: 2).contains { samples[$0] != 0 }
        precondition(left == (target != .right) && right == (target != .left))
    }
}

func testPlayback() {
    var detector = PlaybackStart()
    precondition(detector.sample([1]).isEmpty && detector.sample([1]).isEmpty)
    precondition(detector.sample([1, 2]).isEmpty && detector.sample([1]).isEmpty)
    precondition(detector.sample([1, 3]).isEmpty && detector.sample([1, 3]) == [3])
    precondition(detector.sample([3]).isEmpty && detector.sample(nil).isEmpty)
    precondition(detector.sample([4]).isEmpty && detector.sample([4]).isEmpty)
}

func testPlaybackAutomation(onPhone: SonyMultipoint, onMac: SonyMultipoint, local: String,
                            phone: String, replacement: [UInt8]) {
    var playback = SonyPlayback()
    let toggle = PlaybackShortcut.toggle
    precondition(toggle.action(playback: playback, sources: onMac) == nil)
    _ = playback.configure([0xa1])
    precondition(playback.update([0xa3, 1, 0, 2, 0]))
    precondition(toggle.action(playback: playback, sources: onMac) == .media(.play))
    precondition(playback.update([0xa3, 1, 0, 1, 0]))
    precondition(toggle.action(playback: playback, sources: onPhone) == .media(.pause))
    precondition(PlaybackShortcut.previous.action(playback: playback, sources: onPhone) == .media(.previous))
    precondition(PlaybackShortcut.next.action(playback: playback, sources: onMac) == .media(.next))
    precondition(PlaybackShortcut.switchSource.action(playback: playback, sources: onMac) == .switchTo(phone))
    precondition(PlaybackShortcut.switchSource.action(playback: playback, sources: onPhone) == .switchTo(local))
    precondition(PlaybackShortcut.switchSource.action(playback: playback, sources: SonyMultipoint()) == nil)
    precondition(playback.update([0xa3, 1, 0, 1, 1]))
    precondition(PlaybackShortcut.allCases.allSatisfy { $0.action(playback: playback, sources: onMac) == nil })

    let music: Set<AudioObjectID> = [100]
    let other: Set<AudioObjectID> = [101]
    var automation = PlaybackAutomation()

    // Ignore an existing stream, a short sound and a failed process read.
    precondition(!automation.sample(music, in: onPhone, localID: local, now: 0))
    precondition(!automation.sample(music, in: onPhone, localID: local, now: 1))
    precondition(!automation.sample([], in: onPhone, localID: local, now: 2))
    precondition(!automation.sample(music, in: onPhone, localID: local, now: 3))
    precondition(!automation.sample([], in: onPhone, localID: local, now: 4))
    precondition(!automation.sample(nil, in: onPhone, localID: local, now: 5))
    precondition(!automation.sample([], in: onPhone, localID: local, now: 6))
    precondition(!automation.sample(music, in: onPhone, localID: local, now: 7))
    precondition(automation.sample(music, in: onPhone, localID: local, now: 8))
    precondition(!automation.replyExpired(at: 9.9) && automation.replyExpired(at: 10))
    var stale = automation
    precondition(stale.confirm(in: onPhone, clients: music, now: 11) == nil)
    stale = automation
    precondition(stale.confirm(in: onPhone, clients: other, now: 8.1) == nil)
    stale = automation
    precondition(stale.confirm(in: onMac, clients: music, now: 8.1) == nil)
    let change = automation.confirm(in: onPhone, clients: music, now: 8.1)!
    precondition(change.to.id == local && change.from.id == phone && !automation.awaitingReply)

    // Mere presence on this Mac (or a failed write) never arms a return.
    precondition(!automation.sample([], in: onMac, localID: local, now: 9))
    precondition(!automation.sample([], in: onMac, localID: local, now: 20))
    automation.didTakeOver(change)
    precondition(!automation.sample([], in: onMac, localID: local, now: 21))
    precondition(!automation.sample([], in: onMac, localID: local, now: 25.9))
    precondition(!automation.sample(other, in: onMac, localID: local, now: 26))
    precondition(!automation.sample([], in: onMac, localID: local, now: 27))
    precondition(!automation.sample(nil, in: onMac, localID: local, now: 32))
    precondition(!automation.sample([], in: onMac, localID: local, now: 33))
    precondition(automation.sample([], in: onMac, localID: local, now: 38))
    // A new client just before the source-list reply postpones the return.
    precondition(automation.confirm(in: onMac, clients: other, now: 38.1) == nil)
    precondition(!automation.sample([], in: onMac, localID: local, now: 39))
    precondition(automation.sample([], in: onMac, localID: local, now: 44))
    stale = automation
    precondition(!stale.sample([], in: onPhone, localID: local, now: 44.1) && !stale.returning)
    stale = automation
    stale.interruptSample()
    precondition(stale.confirm(in: onMac, clients: [], now: 44.1) == nil)

    var different = onMac
    var newPhone = replacement
    newPhone[17] = 1
    var laptop = Array(local.utf8)
    laptop += [2, 0x38, 1, 0x0c, 6] + Array("Laptop".utf8)
    precondition(different.updateList([0x39, 2, 2] + laptop + newPhone + [2]))
    stale = automation
    precondition(stale.confirm(in: different, clients: [], now: 44.1) == nil)
    precondition(!stale.sample([], in: different, localID: local, now: 45) && !stale.returning)

    let back = automation.confirm(in: onMac, clients: [], now: 44.1)!
    precondition(back.to.id == phone && back.reverses(change) && !automation.returning)
    precondition(automation.confirm(in: onMac, clients: [], now: 44.2) == nil)
    precondition(!automation.sample([], in: onMac, localID: local, now: 55))
}

@MainActor
func testMacSettings() {
    let domain = "BudRelay.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let options = AutomaticSwitching(defaults: defaults)
    precondition(!options.returnWhenIdle && options.ignoredApps.isEmpty)
    options.setReturnWhenIdle(true)
    options.setIgnored("com.example.chat", ignored: true)
    options.setIgnored("com.example.chat", ignored: true)
    options.setIgnored("", ignored: true)
    let restored = AutomaticSwitching(defaults: defaults)
    precondition(restored.returnWhenIdle && restored.ignoredApps == ["com.example.chat"])
    precondition(Playback.isIgnored("com.example.chat", excluding: restored.ignoredApps))
    precondition(Playback.isIgnored("com.example.Chat.helper.Renderer", excluding: restored.ignoredApps))
    precondition(!Playback.isIgnored("com.example.chatty", excluding: restored.ignoredApps))
    restored.setIgnored("com.example.chat", ignored: false)
    precondition(AutomaticSwitching(defaults: defaults).ignoredApps.isEmpty)

    // No keys are registered by these preference tests.
    let shortcuts = GlobalShortcuts(defaults: defaults)
    precondition(!shortcuts.enabled && !shortcuts.connected)
    shortcuts.setModifiers(.shift)
    shortcuts.setEnabled(true)
    let saved = GlobalShortcuts(defaults: defaults)
    precondition(saved.enabled && saved.modifiers == .shift && saved.error == nil)
    saved.setEnabled(false)
    saved.setConnected(true)
    precondition(!saved.enabled && saved.error == nil)
    precondition(Set(PlaybackShortcut.allCases.map(\.code)).count == PlaybackShortcut.allCases.count)
    precondition(ShortcutModifiers.option.mask != ShortcutModifiers.shift.mask)

    var status = SMAppService.Status.notRegistered
    let login = LoginItem(readStatus: { status }, register: { status = .requiresApproval },
                          unregister: { status = .notRegistered })
    precondition(!login.registered)
    login.setEnabled(true)
    precondition(login.registered && login.status == .requiresApproval)
    status = .enabled
    login.refresh()
    precondition(login.status == .enabled)
    login.setEnabled(false)
    precondition(!login.registered && login.error == nil)
    let denied = LoginItem(readStatus: { .notRegistered }, register: { throw CocoaError(.fileReadNoPermission) })
    denied.setEnabled(true)
    precondition(!denied.registered && denied.error != nil)
}

func testPlaybackController() {
    var player = SonyPlayback()
    precondition(!player.update([0xa3, 1, 0, 2, 0]) && player.command(.play) == nil)
    precondition(player.configure([0xa3, 0xf6]).isEmpty)
    precondition(player.configure([0xa1, 0xf1]) == [[0xa2, 1], [0xa6, 1], [0xf6, 1]])
    // WF-1000XM6 replies while paused, with automatic pause enabled.
    precondition(player.update([0xa3, 1, 0, 2, 0]))
    precondition(player.state == .paused && player.toggle == .play)
    precondition(player.command(.play) == [0xa4, 1, 0, 7] && player.command(.pause) == nil)
    precondition(player.command(.next) == [0xa4, 1, 0, 2] && player.command(.previous) == [0xa4, 1, 0, 3])
    precondition(player.update([0xf7, 1, 0]) && player.autoPause == true)
    precondition(player.autoPauseCommand(false) == [0xf8, 1, 1] && player.autoPauseCommand(true) == nil)
    precondition(player.update([0xf9, 1, 1]) && player.autoPauseCommand(true) == [0xf8, 1, 0])
    precondition(!player.update([0xf7, 1, 2]) && player.autoPause == false)
    precondition(player.update([0xa5, 1, 0, 1, 0]))
    precondition(player.toggle == .pause && player.command(.pause) == [0xa4, 1, 0, 1])
    precondition(player.command(.play) == nil)
    func field(_ name: String) -> [UInt8] { [2, UInt8(name.utf8.count)] + name.utf8 }
    let names: [UInt8] = [0xa9, 1] + field("海") + field("Album") + field("Artist") + [1, 0]
    precondition(player.update(names) && player.title == "海" && player.artist == "Artist")
    for n in 0..<names.count { precondition(!player.update(Array(names.prefix(n)))) }
    precondition(!player.update(names + [0]) && player.title == "海")
    precondition(player.update([0xa7, 1, 1, 0, 1, 0, 1, 0, 1, 0]))
    precondition(player.title == nil && player.artist == nil)
    player.update(names)
    player.sourceChanged()
    precondition(player.title == nil && player.artist == nil && player.command(.next) == nil)
    precondition(player.update([0xa5, 1, 0, 1, 1]) && player.inCall)
    precondition(player.command(.pause) == nil && player.command(.previous) == nil)
    precondition(!player.update(names) && !player.update([0xa3, 1, 0, 1]))
    precondition(!player.update([0xa3, 1, 0, 1, 2]) && player.inCall)
    precondition(player.update([0xa3, 1, 1, 3, 0]) && !player.enabled)
    precondition(player.command(.next) == nil)
    precondition(player.configure([]).isEmpty && !player.supported && player.autoPause == nil)
}

func testSwitchingPause() {
    let domain = "BudRelay.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let options = AutomaticSwitching(defaults: defaults)
    options.pause(until: Date().addingTimeInterval(900))
    precondition(!options.enabled && options.pausedUntil == nil)
    options.setEnabled(true)
    precondition(options.active)
    options.pause(until: Date().addingTimeInterval(900))
    precondition(options.enabled && !options.active)
    let restored = AutomaticSwitching(defaults: defaults)
    precondition(restored.enabled && !restored.active && restored.pausedUntil != nil)
    restored.resume()
    precondition(restored.active && restored.pausedUntil == nil)
    restored.pause(until: Date().addingTimeInterval(3600))
    restored.setEnabled(false)
    precondition(!restored.enabled && restored.pausedUntil == nil)
    restored.setEnabled(true)
    defaults.set(Date.distantPast, forKey: "automaticSwitchingPausedUntil")
    precondition(AutomaticSwitching(defaults: defaults).active)
}

func testSoundTuning() {
    // Read-only WF-1000XM6 responses, in wire order.
    let replies: [[UInt8]] = [
        [0x13, 2, 2], [0x13, 3, 2, 1],
        [0x61, 0x19, 2, 0, 1, 20, 1, 1, 1, 20, 1],
        [0x67, 0x19, 1, 1, 0, 0, 20, 0, 0],
        [0x51, 4, 10, 13, 9, 0, 0, 0x30, 0, 0x31, 0, 0x32, 0, 0x33, 0, 0x20, 0, 0xa0, 0, 0xa1, 0, 0xa2, 0],
        [0x53, 4, 0, 0], [0x57, 4, 0, 10, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6],
        [0xe1, 1, 2], [0xe3, 1, 0], [0xe7, 1, 1],
        [0xf1, 12, 1, 5, 15, 30], [0xf3, 12, 0, 0], [0xf7, 12, 1, 1], [0xfb, 12, 0, 1]
    ]
    var state = SonySettings()
    precondition(SoundTuning.queries([]).isEmpty)
    precondition(SoundTuning.queries([0x6d, 0x57, 0xe2, 0x13, 0xfc]) == [
        [0x60, 0x19], [0x52, 4], [0xe0, 1], [0xe2, 1], [0xe6, 1], [0x12, 3],
        [0xf0, 12], [0xf2, 12], [0xf6, 12], [0xfa, 12]])
    precondition(queriesForFixture([7, 0, 1, 0x12, 0xff]) == [[0x12, 2]])
    precondition(SoundChange.chat(true).command(in: state) == nil)
    precondition(SoundChange.dsee(true).command(in: state) == nil)
    for reply in replies {
        for i in 0..<reply.count { precondition(!state.update(Array(reply.prefix(i)))) }
        precondition(state.update(reply))
    }
    precondition(state.sound.codec == "AAC" && state.sound.dseeActive == true && state.sound.dseeAuto == true)
    precondition(state.sound.isExtreme && state.sound.dseeAvailable)
    precondition(state.sound.chatEnabled == false && state.sound.durations == [5, 15, 30])
    precondition(state.sound.ambientRange == 1...20 && state.sound.voiceRange == 1...20)
    precondition(state.writablePresets.map(\.id) == [0xa0, 0xa1, 0xa2])
    let bands = [-6, -5, -4, -3, -2, 0, 1, 2, 5, 6]
    let curve = SoundChange.equalizer(0xa1, bands)
    precondition(curve.command(in: state) == [0x58, 4, 0xa1, 10, 0, 1, 2, 3, 4, 6, 7, 8, 11, 12])
    precondition(SoundChange.equalizer(0x31, bands).command(in: state) == nil)
    precondition(SoundChange.equalizer(0xa1, []).command(in: state) == nil)
    precondition(SoundChange.equalizer(0xa1, Array(repeating: 7, count: 10)).command(in: state) == nil)
    precondition(!curve.matches(state))
    state.update([0x57, 4, 0xa1, 10, 0, 1, 2, 3, 4, 6, 7, 8, 11, 12])
    precondition(curve.matches(state))
    state.update([0x55, 4, 1, 1, 1])
    precondition(curve.command(in: state) == nil)
    let ambient = SoundChange.transparency(level: 9, voice: true)
    precondition(ambient.command(in: state) == [0x68, 0x19, 1, 1, 0, 1, 9, 0, 0])
    state.update([0x69, 0x19, 1, 1, 1, 0, 20, 1, 2])
    precondition(ambient.command(in: state) == [0x68, 0x19, 1, 1, 1, 1, 9, 1, 2])
    precondition(SoundChange.transparency(level: 21, voice: true).command(in: state) == nil)
    precondition(!state.update([0x61, 0x19, 1, 0, 20, 1, 1]))
    precondition(SoundChange.dsee(false).command(in: state) == [0xe8, 1, 0])
    state.update([0xe5, 1, 1])
    precondition(SoundChange.dsee(false).command(in: state) == nil)
    precondition(SoundChange.chat(true).command(in: state) == [0xf8, 12, 0, 1])
    let chat = SoundChange.chatOptions(sensitivity: 2, duration: 3)
    precondition(chat.command(in: state) == nil)
    state.update([0xf9, 12, 0, 1])
    precondition(SoundChange.chat(false).command(in: state) == [0xf8, 12, 1, 1])
    precondition(chat.command(in: state) == [0xfc, 12, 2, 3])
    state.update([0xfd, 12, 2, 3])
    precondition(chat.matches(state))
    precondition(!state.update([0xfb, 12, 3, 1]))
    for (code, value): (UInt8, String) in [(1,"SBC"),(0x10,"LDAC"),(0x30,"LC3")] {
        precondition(state.update([0x15, 2, code]) && state.sound.codec == value)
    }
    state.sourceChanged()
    precondition(state.sound.codec == nil && state.sound.dseeActive == nil)
}

@MainActor
func testLDAC() {
    precondition(LDACSession.arguments(address: "WF-1000XM6") == nil)
    precondition(LDACSession.arguments(address: "--help") == nil)
    precondition(LDACSession.arguments(address: "02-00-00-00-00-01") ==
        ["--tui-events", "stream", "--input", "hal", "--auto-output", "--takeover",
         "--bitrate", "auto", "--", "02:00:00:00:00:01"])

    let driver = BluetoothOutput(id: 7, uid: "dev.btpipe.output.device", name: "btpipe Output")
    let other = BluetoothOutput(id: 8, uid: "different", name: "btpipe Output")
    precondition(driver.matches(transport: kAudioDeviceTransportTypeVirtual, ldac: true))
    precondition(!driver.canMonitor && driver.displayName == "LDAC Audio")
    precondition(!driver.matches(transport: kAudioDeviceTransportTypeVirtual, ldac: false))
    precondition(!driver.matches(transport: kAudioDeviceTransportTypeBuiltIn, ldac: true))
    precondition(!other.matches(transport: kAudioDeviceTransportTypeVirtual, ldac: true))
    precondition(!other.matches(transport: kAudioDeviceTransportTypeBluetooth, ldac: true))
    precondition(other.matches(transport: kAudioDeviceTransportTypeBluetooth, ldac: false))

    var status = LDACStatus(phase: .connecting)
    status.receive("invalid")
    status.receive(#"{"Playback":{"Progress":{"sent":{"secs":1}}}}"#)
    precondition(status.phase == .connecting)
    status.receive(#"{"Playback":{"Configured":{"target_kbps":990,"device":"WF-1000XM6"}}}"#)
    precondition(status.targetKbps == 990 && status.phase == .connecting)
    var missing = status
    missing.receive(#"{"Error":"btpipe Output driver is not loaded"}"#)
    missing.finish()
    precondition(missing.failure?.contains("Install the driver") == true && !missing.active)
    status.receive(#"{"Playback":{"CaptureReady":{"input":"Hal","source_rate_hz":48000}}}"#)
    precondition(status.phase == .waiting)
    status.receive(#"{"Playback":{"VolumeChanged":{"Hardware":{"level":75}}}}"#)
    precondition(status.volume == .hardware)
    status.receive(#"{"Playback":{"VolumeChanged":"Software"}}"#)
    precondition(status.volume == .software)
    status.receive(#"{"Playback":{"VolumeChanged":{"Hardware":{"level":128}}}}"#)
    precondition(status.volume == .software)
    status.receive(#"{"Playback":{"Progress":{"sent":{"secs":1}}}}"#)
    status.receive(#"{"Playback":{"BitrateChanged":{"target_kbps":660}}}"#)
    precondition(status.phase == .streaming && status.targetKbps == 660)
    status.receive(#"{"Playback":"Suspended"}"#)
    precondition(status.phase == .waiting)
    status.receive(#"{"Playback":{"Progress":{"sent":{"secs":2}}}}"#)
    precondition(status.phase == .streaming)
    status.phase = .stopping
    status.receive(#"{"Playback":{"WaitingForAudio":"Hal"}}"#)
    status.finish()
    precondition(status.phase == .stopped && !status.active && status.targetKbps == nil && status.volume == nil)

    let earbuds = BluetoothOutput(id: 9, uid: "02-00-00-00-00-01:output", name: "WF-1000XM6")
    let address = "02:00:00:00:00:01"
    let destination = NativeAudioReturn(target: earbuds, address: address)!
    let rediscovered = BluetoothOutput(id: 41, uid: earbuds.uid, name: earbuds.name)
    let different = BluetoothOutput(id: 9, uid: "02-00-00-00-00-02:output", name: earbuds.name)
    precondition(NativeAudioReturn(target: different, address: address) == nil)
    precondition(NativeAudioReturn(target: driver, address: address) == nil)
    precondition(destination.action(current: nil, fallback: nil, published: nil) == .wait)
    precondition(destination.action(current: 1, fallback: 1, published: nil) == .reconnect)
    precondition(destination.action(current: 1, fallback: 1, published: different) == .reconnect)
    precondition(destination.action(current: 1, fallback: 1, published: rediscovered) == .select)
    precondition(destination.action(current: 41, fallback: 1, published: rediscovered) == .restored)
    precondition(destination.action(current: 2, fallback: 1, published: rediscovered) == .respectSelection)

    // Exercise the real pipe lifecycle with silent workers. Never run btpipe here.
    var returns = 0
    var shouldSucceed = true
    let codecDomain = "BudRelay.tests.calls." + UUID().uuidString
    let codecDefaults = UserDefaults(suiteName: codecDomain)!
    defer { codecDefaults.removePersistentDomain(forName: codecDomain) }
    let session = LDACSession(defaults: codecDefaults, route: { .other }, restore: { requested in
        precondition(requested.target == earbuds && requested.address == address)
        returns += 1
        try? await Task.sleep(for: .milliseconds(50))
        return shouldSucceed
    })
    final class Inputs {
        @Published var output: BluetoothOutput?
        @Published var bluetooth: CBManagerState = .poweredOn
        @Published var playback = SonyPlayback()
    }
    let inputs = Inputs()
    session.monitor(output: inputs.$output, bluetooth: inputs.$bluetooth, playback: inputs.$playback)
    func simulate(_ script: String) {
        let worker = Process()
        worker.executableURL = URL(fileURLWithPath: "/bin/sh")
        worker.arguments = ["-c", script]
        session.launch(worker, destination: destination)
    }
    func waitFor(_ condition: () -> Bool) {
        let until = Date().addingTimeInterval(3)
        while !condition() && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(condition(), "Unexpected worker status \(session.status.phase)")
    }
    let stream = #"echo '{"Playback":{"Configured":{"target_kbps":990}}}'; echo '{"Playback":{"Progress":{"sent":{}}}}'; read -r line"#
    simulate(stream)
    waitFor { session.status.phase == .streaming }
    // Closing every UI observer must leave the worker running. The service
    // still stops a session on route loss, a call or Bluetooth power-off.
    let observer = session.$status.sink { _ in }
    observer.cancel()
    inputs.output = nil
    inputs.output = driver
    inputs.output = driver
    precondition(session.running && session.status.phase == .streaming)
    inputs.output = nil
    waitFor { !session.running }
    precondition(session.status.phase == .stopped)
    simulate(stream)
    waitFor { session.status.phase == .streaming }
    inputs.bluetooth = .poweredOff
    waitFor { !session.running }
    precondition(session.status.phase == .stopped)
    inputs.bluetooth = .poweredOn
    simulate(stream)
    waitFor { session.status.phase == .streaming }
    _ = inputs.playback.configure([0xa1])
    inputs.playback.update([0xa5, 1, 0, 1, 1])
    waitFor { !session.running }
    precondition(session.status.phase == .stopped)
    inputs.playback = SonyPlayback()
    simulate(stream)
    waitFor { session.status.phase == .streaming }
    precondition(returns == 0)
    session.stop(restoreNative: true)
    session.stop(restoreNative: true)
    waitFor { session.status.phase == .restoring }
    precondition(session.running)
    waitFor { !session.running }
    precondition(session.status.phase == .stopped && returns == 1)
    simulate(stream)
    waitFor { session.status.phase == .streaming }
    shouldSucceed = false
    session.stop(restoreNative: true)
    waitFor { !session.running }
    if case .failed(let reason) = session.status.phase {
        precondition(reason.contains("restore"))
    } else { preconditionFailure("Native reconnect failure needs feedback") }
    precondition(returns == 2)
    simulate(stream)
    waitFor { session.status.phase == .streaming }
    session.stop(restoreNative: true)
    waitFor { session.status.phase == .restoring }
    inputs.bluetooth = .poweredOff
    waitFor { !session.running }
    precondition(session.status.phase == .stopped && returns == 3)
    inputs.bluetooth = .poweredOn
    simulate(#"echo '{"Error":"headset did not advertise Stereo LDAC at 48000 Hz"}'; exit 1"#)
    waitFor { !session.running }
    precondition(session.status.failure?.contains("Sound Quality in Earbud Settings") == true)
    simulate("exit 1")
    waitFor { !session.running }
    if case .failed = session.status.phase {} else { preconditionFailure("Unexpected exit needs feedback") }
    session.dismissFailure()
    precondition(session.status.phase == .idle && returns == 3)
    // Opting into call fallback requests the exact original native route.
    session.selectPair("test-pair")
    session.setPreference(\.nativeForCalls, true)
    shouldSucceed = true
    simulate(stream)
    waitFor { session.status.phase == .streaming }
    _ = inputs.playback.configure([0xa1])
    inputs.playback.update([0xa5, 1, 0, 1, 1])
    waitFor { !session.running }
    precondition(session.status.phase == .stopped && returns == 4)
    testLDACRecovery(destination: destination, driver: driver)
}

@MainActor
func testDeviceInfo() {
    var settings = SonySettings()
    precondition(queriesForFixture([7, 0, 1, 0x11, 0xff]) == [[0x12, 1]])
    let version: [UInt8] = [5, 2, 5, 0x32, 0x2e, 0x30, 0x2e, 0x35]
    precondition(settings.update(version) && settings.firmware == "2.0.5")
    for n in 0..<version.count { precondition(!settings.update(Array(version.prefix(n)))) }
    precondition(!settings.update(version + [0]) && !settings.update([5, 2, 2, 0, 48]))
    precondition(settings.firmware == "2.0.5")
    precondition(settings.update([0x13, 1, 1, 1]) && settings.leftConnected == true && settings.rightConnected == true)
    precondition(settings.update([0x15, 1, 1, 0]) && settings.rightConnected == false)
    precondition(!settings.update([0x13, 1, 0, 2]) && settings.leftConnected == true)

    let domain = "BudRelay.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let a = BluetoothOutput(id: 1, uid: "first-pair", name: "WF-1000XM6")
    let b = BluetoothOutput(id: 2, uid: "second-pair", name: "WF-1000XM6")
    let start = Date(timeIntervalSince1970: 1000)
    func at(_ minutes: Int) -> Date { start.addingTimeInterval(Double(minutes * 60)) }
    let history = DeviceHistory(defaults: defaults, now: start)
    precondition(history.key == nil && !history.keepHistory)
    history.connected(a, at: start)
    history.rename("  Travel\n  ")
    history.updateFirmware("2.0.5")
    precondition(history.title(for: a) == "Travel" && history.title(for: b) == b.name)
    precondition(history.key?.contains(a.uid) == false)
    func levels(_ i: UInt8) -> Batteries { Batteries(left: Battery(80-i), right: Battery(60-i), chargingCase: Battery(99)) }
    for i in 0...5 { history.record(levels(UInt8(i)), listening: true, at: at(i * 2)) }
    precondition(history.profile.samples.count == 6)
    precondition(history.profile.remainingMinutes(at: at(10)) == 110)
    precondition(history.profile.remainingMinutes(at: at(16)) == nil)
    let temporary = DeviceHistory(defaults: defaults, now: at(10))
    precondition(temporary.profile.name == "Travel" && temporary.profile.samples.isEmpty)
    history.setKeepHistory(true)
    let saved = DeviceHistory(defaults: defaults, now: at(10))
    precondition(saved.profile.samples.count == 6 && saved.profile.connectedAt == start)
    precondition(saved.profile.firmware == "2.0.5")
    var charging = levels(6)
    charging.right = Battery(54, charging: true)
    for boundary in [BatterySample(date: at(11), values: charging, listening: true),
                     BatterySample(date: at(11), values: levels(6), listening: false),
                     BatterySample(date: at(11), values: levels(0), listening: true),
                     BatterySample(date: at(11), values: Batteries(left: Battery(62)), listening: true),
                     BatterySample(date: at(17), values: levels(6), listening: true)] {
        var copy = saved.profile
        copy.record(boundary)
        precondition(copy.remainingMinutes(at: boundary.date) == nil)
    }
    history.connected(b, at: at(12))
    precondition(history.profile.samples.isEmpty && history.profile.name.isEmpty && history.profile.firmware == nil)
    history.connected(a, at: at(13))
    precondition(history.title(for: a) == "Travel" && history.profile.samples.count == 6)
    precondition(history.profile.remainingMinutes(at: at(13)) == nil)
    history.setKeepHistory(false)
    precondition(DeviceHistory(defaults: defaults, now: at(14)).profile.samples.isEmpty)
    history.clearSamples()
    precondition(history.profile.samples.isEmpty && history.profile.name == "Travel")
    var expired = saved.profile
    expired.trim(at: at(1451))
    precondition(expired.samples.isEmpty)

    var player = SonyPlayback()
    func decision(_ source: String? = "phone") -> PlaybackResume {
        PlaybackResume.decision(target: "phone", active: source, playback: player)
    }
    precondition(decision() == .cancel)
    _ = player.configure([0xa1])
    precondition(decision() == .wait)
    precondition(player.update([0xa3, 1, 0, 2, 0]) && decision() == .play)
    precondition(decision("mac") == .cancel && decision(nil) == .cancel)
    precondition(player.update([0xa3, 1, 0, 1, 0]) && decision() == .finished)
    precondition(player.update([0xa3, 1, 0, 2, 1]) && decision() == .cancel)
    precondition(player.update([0xa3, 1, 1, 3, 0]) && decision() == .wait)
}

MainActor.assumeIsolated { testChargeMonitoring(); testChargingReports(); testFeatureSweep(); testEarbudConnection(); testDeviceInfo(); testMacSettings(); testLDAC() }
testSoundTuning()
testEarbudSettings()
testPowerControls()
MainActor.assumeIsolated { testProfiles() }
testPlaybackController()
testSwitchingPause()
testBatteries()
testLocator()
testPlayback()
testDeviceProfiles()
MainActor.assumeIsolated { testGenericBluetooth() }
testDiscovery()
testFraming()
testControls()
testCaseBattery()
testMicrophoneMatching()
testMultipoint()
testSharedControls()
testControlRecovery()
MainActor.assumeIsolated { testReliability() }
testDailyUse()
print("Preferred earbuds, multipoint recovery, interruption guards, diagnostics, Fast Pair charging, charge alerts, charging sessions, menu battery, configurable alerts, uneven drain, single-bud batteries, usage, widget messages, shortcut bindings, codec policy, call detection, link telemetry, audio route recovery, connection status and history, discovery, RFCOMM stalls and reconnects, Sony controls, earbud settings, power, per-app profiles, Quick Access, microphone controls, sound tuning, LDAC simulation, Fast Pair stream, battery alerts, locator audio, playback controls, automatic pause, switching, switch-back, app rules, shortcut and login settings, device info, battery history, paired devices and playback resume passed")
