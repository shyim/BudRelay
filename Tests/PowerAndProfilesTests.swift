import Foundation

func testPowerControls() {
    var settings = EarbudSettings()
    let identity: [UInt8] = [0xd1, 0xd4, 0, 1, 30] + Array("TWS_ONE_SIDE_USE_NCASM_SETTING".utf8)
        + [38] + Array("TWS_ONE_SIDE_USE_NCASM_SETTING_SUMMARY".utf8)
    let saver: [UInt8] = [0x21, 11, 20, 3, 0x57, 0xe2, 0xfc, 1, 0xf5]
    let care: [[UInt8]] = [[0x21, 1, 80], [0x23, 1, 0, 1], [0x27, 1, 1]]
    precondition(!settings.update(identity, on: .audio))
    precondition(!settings.update(saver, on: .audio))
    precondition(!settings.update(care[0], on: .peripherals))
    settings.configure([0x2b, 0xd4], on: .audio)
    settings.configure([0x22], on: .peripherals)
    precondition(settings.queries(on: .audio) == [[0xd0, 0xd4, 1], [0x20, 11], [0x26, 11]])
    precondition(settings.queries(on: .peripherals) == [[0x20, 1], [0x22, 1], [0x26, 1]])
    precondition(!settings.update([0xd7, 0xd4, 0, 1], on: .audio))
    precondition(settings.write(.batteryCare(true)) == nil && settings.write(.autoPowerSave(true)) == nil)

    func read(_ packet: [UInt8], _ table: SonyTable) {
        for end in packet.indices {
            precondition(!settings.update(Array(packet.prefix(end)), on: table))
        }
        precondition(!settings.update(packet, on: table == .audio ? .peripherals : .audio))
        precondition(settings.update(packet, on: table))
    }
    for packet in care { read(packet, .peripherals) }
    read(identity, .audio)
    read([0xd7, 0xd4, 0, 1], .audio)
    read(saver, .audio)
    read([0x27, 11, 1, 1], .audio)
    precondition(settings.batteryCare == false && settings.careAvailable && settings.chargeLimit == 80)
    precondition(settings.savingThreshold == 20 && settings.autoPowerSave == false && settings.savingActive == false)
    precondition(settings.limitedFunctions == [0x57, 0xe2, 0xfc])
    precondition(settings.singleEarbud == false && settings.sidetone == nil)
    precondition(settings.write(.sidetone(true)) == nil)
    precondition(settings.write(.batteryCare(false)) == nil)
    precondition(!settings.update([0x21, 1, 101], on: .peripherals))
    precondition(!settings.update([0x27, 1, 2], on: .peripherals))
    precondition(!settings.update([0x21, 11, 12, 255, 0], on: .audio))
    precondition(!settings.update([0x27, 11, 1, 2], on: .audio))
    precondition(!settings.update([0xd7, 0xd4, 1, 1], on: .audio))

    func check(_ change: EarbudChange, _ command: [UInt8], _ table: SonyTable, _ response: [UInt8]) {
        guard let write = settings.write(change) else { preconditionFailure("Missing power command") }
        precondition(write.command == command && write.table == table && write.query == [response[0] - 1, response[1]])
        precondition(!write.confirms(response, on: table == .audio ? .peripherals : .audio))
        var notification = response
        notification[0] += 2
        precondition(settings.update(notification, on: table))
        precondition(!write.confirms(notification, on: table))
        precondition(!write.confirms(Array(response.dropLast()), on: table))
        precondition(settings.update(response, on: table) && write.confirms(response, on: table))
        precondition(settings.write(change) == nil)
    }
    check(.batteryCare(true), [0x28, 1, 0], .peripherals, [0x27, 1, 0])
    check(.autoPowerSave(true), [0x28, 11, 0, 0], .audio, [0x27, 11, 0, 1])
    precondition(settings.autoPowerSave == true && settings.savingActive == false)
    check(.singleEarbud(true), [0xd8, 0xd4, 0, 0], .audio, [0xd7, 0xd4, 0, 0])
    precondition(settings.singleEarbud == true && settings.sidetone == nil)
    read([0x25, 1, 1, 0], .peripherals)
    precondition(settings.write(.batteryCare(false)) == nil)
    read([0x29, 11, 0, 0], .audio)
    precondition(settings.savingActive == true)
    check(.autoPowerSave(false), [0x28, 11, 1, 0], .audio, [0x27, 11, 1, 0])
    var different = identity
    different[5] ^= 1
    precondition(!settings.update(different, on: .audio))
    precondition(settings.write(.singleEarbud(false)) == nil && settings.singleEarbud == nil)
    settings.startRefresh()
    precondition(settings.chargeLimit == nil && settings.savingThreshold == nil && settings.savingActive == nil)
    precondition(settings.write(.batteryCare(true)) == nil && settings.write(.autoPowerSave(true)) == nil)
}

@MainActor
func testProfiles() {
    var player = SonyPlayback()
    var sources = SonyMultipoint()
    let mac = "02:00:00:00:00:0A"
    let phone = "02:00:00:00:00:0B"
    let devices: [UInt8] = [0x37, 0, 2] + Array(mac.utf8) + [1, 0] + Array(phone.utf8) + [2, 0]
    sources.configure([0x30])
    _ = player.configure([0xa1])
    func context() -> SoundContext? { SoundContext.detect(player, sources: sources, localID: mac.lowercased()) }
    precondition(context() == nil)
    precondition(player.update([0xa3, 1, 0, 1, 0]) && context() == nil)
    precondition(sources.updateList(devices + [1]) && context() == .mac)
    precondition(sources.updateList(devices + [2]) && context() == .other)
    var deviceRules = ProfilePreferences()
    deviceRules[.paired(phone.lowercased())] = SoundProfile(mode: .transparency)
    let storedRules = try! JSONEncoder().encode(deviceRules)
    precondition(!String(decoding: storedRules, as: UTF8.self).contains(phone))
    let loaded = try! JSONDecoder().decode(ProfilePreferences.self, from: storedRules)
    precondition(SoundContext.detect(player, sources: sources, localID: mac, profiles: loaded) == .paired(phone))
    precondition(loaded[.paired(phone)].mode == .transparency && loaded[.paired(mac)].isEmpty)
    precondition(SoundContext.detect(player, sources: sources, localID: nil) == nil)
    precondition(SoundContext.detect(player, sources: sources, localID: "other") == nil)
    precondition(player.update([0xa5, 1, 0, 2, 0]) && context() == .idle)
    precondition(player.update([0xa5, 1, 0, 3, 0]) && context() == .idle)
    precondition(player.update([0xa5, 1, 0, 1, 1]) && context() == nil)
    precondition(player.update([0xa5, 1, 1, 1, 0]) && context() == nil)
    precondition(SoundContext.idle.delay > SoundContext.mac.delay)

    var settings = SonySettings()
    var power = EarbudSettings()
    for reply: [UInt8] in [[0x67, 0x19, 1, 1, 0, 0, 20, 0, 0],
                            [0x51, 4, 10, 13, 2, 0, 0, 0x30, 0], [0x53, 4, 0, 0], [0x57, 4, 0, 0],
                            [0xf3, 12, 0, 0], [0xf7, 12, 1, 1]] {
        precondition(settings.update(reply))
    }
    let profile = SoundProfile(mode: .transparency, preset: 0x30, chat: true)
    let functions: Set<UInt8> = [8, 0x10, 0x20]
    func steps() -> [SoundProfile.Step]? { profile.steps(in: settings, functions: functions, earbuds: power) }
    precondition(steps() == [.noise(.transparency), .equalizer(0x30), .speakToChat(true)])
    precondition(profile.steps(in: settings, functions: [8], earbuds: power) == nil)
    precondition(SoundProfile(preset: 0xff).steps(in: settings, functions: functions, earbuds: power) == nil)
    power.configure([0x2b], on: .audio)
    precondition(power.update([0x21, 11, 20, 3, 0x57, 0xe2, 0xfc, 1, 0xf5], on: .audio))
    precondition(power.update([0x27, 11, 0, 0], on: .audio))
    precondition(steps() == nil)
    precondition(power.update([0x29, 11, 0, 1], on: .audio))
    precondition(settings.update([0x67, 0x19, 1, 1, 1, 0, 20, 0, 0]))
    precondition(steps() == [.equalizer(0x30), .speakToChat(true)])
    precondition(settings.update([0x57, 4, 0x30, 0]) && settings.update([0xf7, 12, 0, 1]))
    precondition(steps() == [])

    let name = "BudRelay.tests.profiles." + UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let a = BluetoothOutput(id: 20, uid: "fake-output-a", name: "WF-1000XM6")
    let b = BluetoothOutput(id: 21, uid: "fake-output-b", name: "WF-1000XM6")
    let sony = SonyControls()
    let model = AdaptiveProfiles(defaults: defaults)
    model.observe(a, sony: sony)
    model.setEnabled(true, on: a)
    precondition(!model.preferences.enabled && sony.output == nil)
    model.set(profile, for: .mac, on: b)
    precondition(model.preferences.profiles.isEmpty)
    model.set(profile, for: .mac, on: a)
    model.set(SoundProfile(mode: .off), for: .idle, on: a)
    precondition(!model.preferences.enabled && model.preferences[.other].isEmpty)
    model.observe(b, sony: sony)
    precondition(model.preferences.profiles.isEmpty)
    model.observe(a, sony: sony)
    precondition(model.preferences[.mac] == profile && model.preferences[.idle].mode == .off)
    model.set(SoundProfile(), for: .mac, on: a)
    model.set(SoundProfile(), for: .idle, on: a)
    precondition(model.preferences.profiles.isEmpty && !model.preferences.enabled)

    let legacy = Data(#"{"profiles":["This Mac",{"chat":false},"Idle",{"chat":true}],"enabled":true}"#.utf8)
    let decoded = try! JSONDecoder().decode(ProfilePreferences.self, from: legacy)
    precondition(decoded.enabled && decoded[.mac].chat == false && decoded[.idle].chat == true)
    precondition(decoded.resolve(.mac, keeping: nil) { preconditionFailure("No rules") } == .mac)
    let first = SoundContext.app("org.example.player")
    let second = SoundContext.app("org.example.video")
    model.set(profile, for: first, on: a)
    model.set(SoundProfile(chat: false), for: second, on: a)
    model.observe(b, sony: sony)
    precondition(model.preferences.apps.isEmpty)
    model.observe(a, sony: sony)
    var saved = model.preferences
    precondition(saved[first] == profile && saved[second].chat == false)
    precondition(saved.resolve(.idle, keeping: first) { preconditionFailure("Idle") } == .idle)
    precondition(saved.resolve(.other, keeping: first) { preconditionFailure("Other device") } == .other)
    precondition(saved.resolve(nil, keeping: first) { preconditionFailure("No playback") } == nil)
    precondition(saved.resolve(.mac, keeping: nil) { nil } == nil)
    precondition(saved.resolve(.mac, keeping: nil) { ["org.example.playerExtra"] } == .mac)
    precondition(saved.resolve(.mac, keeping: nil) { ["ORG.EXAMPLE.PLAYER.helper"] } == first)
    let both: Set<String> = ["org.example.video", "org.example.player"]
    precondition(saved.resolve(.mac, keeping: nil) { both } == first)
    precondition(saved.resolve(.mac, keeping: second) { both } == second)
    precondition(saved.resolve(.mac, keeping: first) { ["org.example.video"] } == second)
    let nested = SoundContext.app("org.example.player.helper")
    saved[nested] = profile
    precondition(saved.resolve(.mac, keeping: first) { ["org.example.player.helper.Audio"] } == nested)
    saved.enabled = true
    saved[nested] = SoundProfile()
    saved[first] = SoundProfile()
    precondition(saved.enabled)
    saved[second] = SoundProfile()
    precondition(!saved.enabled && saved.apps.isEmpty)
}
