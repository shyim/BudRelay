import Foundation

// Synthetic negotiation and service records. No scanner, sockets or audio.
func testDeviceProfiles() {
    let uid = "02-00-00-00-00-AB:output"
    let plain = BluetoothOutput(id: 3, uid: uid, name: "WF-1000XM6")
    precondition(!plain.hasSonyService && !plain.canMonitor)
    precondition(plain.bluetoothAddress == "02:00:00:00:00:ab")
    precondition(BluetoothOutput(id: 4, uid: uid + "other", name: plain.name).bluetoothAddress == nil)
    precondition(BluetoothOutput(id: 4, uid: "02-00-00-00-00-AB:input", name: plain.name).bluetoothAddress == nil)
    var renamed = BluetoothOutput(id: 3, uid: uid, name: "Travel")
    renamed.profile = DeviceProfile(services: [.sonyMDR2])
    precondition(renamed.hasSonyService && renamed.canMonitor && !renamed.profile.fastPair)
    precondition(!renamed.sameRoute(as: plain))
    let stream = BluetoothOutput(id: 4, uid: uid, name: "Other buds", profile: DeviceProfile(services: [.fastPair]))
    precondition(stream.canMonitor && !stream.hasSonyService)
    var combined = stream
    combined.profile = DeviceProfile(services: [.fastPair, .sonyMDR2])
    precondition(combined != stream && combined.sameRoute(as: stream))
    precondition(combined.hasSonyService && combined.profile.fastPair)
    let driver = BluetoothOutput(id: 9, uid: BluetoothOutput.ldacUID, name: plain.name, profile: combined.profile)
    precondition(!driver.canMonitor && !driver.hasSonyService && !driver.sameRoute(as: combined))
    let address = "02-00-00-00-00-AB"
    let remembered = NativeAudioReturn.remembered(key: DeviceHistory.identifier(uid),
        addresses: [address], names: [address: "Travel"])
    precondition(remembered?.target.name == "Travel")
    precondition(remembered?.action(current: 3, fallback: nil, published: renamed) == .restored)
    precondition(remembered?.action(current: 3, fallback: 3, published: stream) == .select)

    let version: [UInt8] = [1, 0, 3, 0, 0, 0, 0, 0]
    let legacy: [UInt8] = [1, 0, 0x40, 0x10]
    let commands: [UInt8] = [7, 0, 9, 0x29, 255, 0x2a, 255, 0x11, 255, 0x12, 255, 0x57, 0x13,
                              0x6d, 0x0b, 0xd2, 0x22, 0xa1, 0x14, 0x28, 255]
    let anc: [UInt8] = [0x68, 0x19, 1, 1, 1, 0, 20, 0, 0]
    func identity(_ model: String) -> [UInt8] { [5, 1, UInt8(model.utf8.count)] + Array(model.utf8) }
    func negotiate(_ model: String?, _ table: [UInt8], second: Bool = true) -> SonyCapabilities {
        var link = SonyHandshake()
        precondition(link.receive(table) == .ignore)
        precondition(link.receive(identity("WF-1000XM6")) == .ignore)
        var reply = version
        if !second { reply[7] = 1 }
        precondition(link.receive(reply) == .requestIdentity)
        precondition(link.receive([5, 1, 2, 65]) == .ignore)
        precondition(link.receive(identity("WF-1000XM6\n")) == .ignore)
        if let model { precondition(link.receive(identity(model)) == .identified) }
        guard case let .ready(result) = link.receive(table) else { preconditionFailure() }
        precondition(link.receive(identity("WF-1000XM6")) == .ignore)
        precondition(link.receive(commands) == .ignore && link.capabilities == result)
        return result
    }
    precondition(SonyProtocolVersion(legacy) == .legacy([0x40, 0x10]))
    precondition(SonyProtocolVersion(version) == .mdr2(version: [3, 0, 0, 0], peripherals: true))
    for invalid in [legacy, [1, 0, 1], [1, 0, 3, 0, 0, 0, 1, 0], [1, 0, 3, 0, 0, 0, 0, 2]] {
        var link = SonyHandshake()
        precondition(link.receive(invalid) == .unsupported && link.capabilities == nil)
    }
    var malformed = SonyHandshake()
    precondition(malformed.receive(version) == .requestIdentity)
    precondition(malformed.receive([7, 0, 1, 0x6d]) == .unsupported)
    precondition(SonyTable.revisions(in: [7, 0, 2, 0x57, 1, 0x57, 2]) == nil)

    let xm6 = negotiate("WF-1000XM6", commands)
    precondition(xm6.extended && xm6.peripherals && xm6.model?.allowsLDAC == true && !xm6.headphones)
    precondition(xm6.functions.contains(0xa1) && xm6.functions.contains(0xd2))
    precondition(!xm6.functions.contains(0x28) && xm6.permitsWrite(anc, on: .audio))
    precondition(!negotiate("WF-1000XM6", commands, second: false).peripherals)
    let empty = negotiate("WF-1000XM6", [7, 0, 0])
    precondition(!empty.accepts([0x67, 0x19], on: .audio) && !empty.permitsWrite(anc, on: .audio))
    precondition(!empty.permitsWrite([0x58, 4, 0, 0], on: .audio))
    precondition(!empty.permitsWrite([0xa4, 1, 0, 7], on: .audio))
    precondition(!empty.permitsWrite([0xd8, 0xd2, 0, 0], on: .audio))
    let changed = negotiate("WF-1000XM6", [7, 0, 3, 0x6d, 12, 0x57, 20, 0xd2, 35])
    precondition(changed.telemetryOnly && !changed.permitsWrite([0xd8, 0xd2, 0, 0], on: .audio))
    precondition(xm6.permitsWrite([0xa4, 1, 0, 7], on: .audio))
    for model in ["WF-1000XM5", "WH-1000XM5", "WH-1000XM6", "LinkBuds", "LinkBuds S", "WF-LS910N", "LinkBuds Open"] {
        let caps = negotiate(model, commands)
        precondition(caps.model != nil && !caps.extended && !caps.peripherals && caps.model?.allowsLDAC == false)
        precondition(!caps.functions.contains(0xd2) && !caps.functions.contains(0xa1))
        precondition(caps.permitsWrite(anc, on: .audio) && caps.permitsWrite([0x58, 4, 0, 0], on: .audio))
        precondition(!caps.permitsWrite([0x58, 4, 0xa0, 1, 6], on: .audio))
        precondition(!caps.permitsWrite([0xd8, 0xd2], on: .audio) && !caps.permitsWrite([0x38, 0], on: .peripherals))
        precondition(!caps.accepts([0x37, 0], on: .peripherals) && !caps.accepts([0xa3, 1], on: .audio))
        let queries = SonySettings.queries(for: caps.functions)
        precondition(queries.contains([0x22, 8]) == model.hasPrefix("WH-"))
        precondition(queries.contains([0x22, 9]) == !model.hasPrefix("WH-"))
    }
    let mismatch = negotiate("WH-1000XM5", [7, 0, 3, 0x57, 0x09, 0x6d, 0xfe, 0x20, 255])
    precondition(!mismatch.noise && !mismatch.equalizer)
    precondition(SonySettings.queries(for: mismatch.functions) == [[0x22, 0]])
    for unknown in [nil, "WF-1000XM6 Pro", "Unknown"] {
        let caps = negotiate(unknown, commands)
        precondition(!caps.extended && !caps.noise && !caps.equalizer)
        precondition(!caps.permitsWrite(anc, on: .audio) && !caps.accepts([0x67, 0x19], on: .audio))
        precondition(caps.accepts([0x23, 9], on: .audio) && !caps.accepts([0x25, 0xff], on: .audio))
    }
    let basic = negotiate("LinkBuds S", [7, 0, 2, 0x21, 0xff, 0x22, 0xff])
    precondition(SonySettings.queries(for: basic.functions) == [[0x22, 1], [0x22, 2]])
    var settings = SonySettings()
    let now = Date()
    precondition(settings.update([0x23, 0, 60, 0], at: now) && settings.headphoneBattery?.battery.level == 60)
    precondition(settings.update([0x25, 8, 91, 1, 20], at: now))
    precondition(settings.headphoneBattery?.battery == Battery(91, charging: true) && settings.batteries == Batteries(headphones: Battery(91, charging: true)))
    precondition(!settings.update([0x23, 8, 91, 1]) && !settings.update([0x25, 0, 80, 2]))
    settings.expireBatteries(at: now.addingTimeInterval(300))
    precondition(settings.headphoneBattery == nil)
    precondition(settings.update([0x23, 1, 70, 0, 40, 1]))
    precondition(settings.batteries == Batteries(left: Battery(70), right: Battery(40, charging: true)))
    var decoder = FastPairStream()
    guard case .battery(let values) = decoder.consume([3, 3, 0, 3, 75, 0xc1, 100])?.first else { preconditionFailure() }
    var generic = SonySettings()
    generic.receiveFastPair(values)
    precondition(generic.batteries.right == Battery(65, charging: true) && generic.mode == nil)
    print("Device service discovery, MDR profiles, unsupported writes and single and dual batteries passed")
}
