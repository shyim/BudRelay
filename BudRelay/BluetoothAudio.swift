import AudioToolbox
import Combine
import CoreAudio
import IOBluetooth

// Only the current Bluetooth output or our explicitly active LDAC route may
// be controlled. Never fall back to Mac speakers.
struct BluetoothOutput: Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    var profile = DeviceProfile(services: [])

    static var defaultAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                   mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    static var defaultInputAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                   mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    static var muteAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                   mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    }

    static var volumeAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                   mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T>(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress, into value: inout T) -> Bool {
        var address = address
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0) == noErr
        }
    }

    static let ldacUID = "dev.btpipe.output.device"
    var isLDAC: Bool { uid == Self.ldacUID }
    var displayName: String { isLDAC ? "LDAC Audio" : name }
    var canMonitor: Bool { !isLDAC && profile.canMonitor }
    var isGenericHeadset: Bool { !isLDAC && profile.genericHeadset }
    var hasSonyService: Bool { !isLDAC && profile.sony }

    // Route checks are deliberately independent of the asynchronous SDP result.
    func sameRoute(as other: Self?) -> Bool {
        id == other?.id && uid == other?.uid && name == other?.name
    }

    var isCurrent: Bool { sameRoute(as: Self.current(ldac: isLDAC)) }

    func matches(transport: UInt32, ldac: Bool) -> Bool {
        if ldac { return isLDAC && transport == kAudioDeviceTransportTypeVirtual }
        return !isLDAC && (transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE)
    }

    static var defaultID: AudioDeviceID? {
        var id = AudioDeviceID(0)
        guard read(AudioObjectID(kAudioObjectSystemObject), defaultAddress, into: &id), id != 0 else { return nil }
        return id
    }

    static func isBuiltIn(_ id: AudioDeviceID) -> Bool {
        var address = defaultAddress
        address.mSelector = kAudioDevicePropertyTransportType
        var transport: UInt32 = 0
        return read(id, address, into: &transport) && transport == kAudioDeviceTransportTypeBuiltIn
    }

    static func current(ldac: Bool = false) -> BluetoothOutput? {
        guard let id = defaultID else { return nil }
        return output(id, ldac: ldac)
    }

    private static func output(_ id: AudioDeviceID, ldac: Bool) -> BluetoothOutput? {
        var transport = UInt32(0)
        var address = defaultAddress
        address.mSelector = kAudioDevicePropertyTransportType
        guard read(id, address, into: &transport) else { return nil }
        func string(_ selector: AudioObjectPropertySelector) -> String? {
            address.mSelector = selector
            var value: Unmanaged<CFString>?
            guard read(id, address, into: &value), let value else { return nil }
            return value.takeRetainedValue() as String
        }
        guard let name = string(kAudioObjectPropertyName), let uid = string(kAudioDevicePropertyDeviceUID) else { return nil }
        let output = BluetoothOutput(id: id, uid: uid, name: name)
        return output.matches(transport: transport, ldac: ldac) ? output : nil
    }

    // Bluetooth takeover removes the original Core Audio device. Its ID can
    // be recycled, so resolve its persistent UID again after reconnecting.
    func republished() -> BluetoothOutput? {
        guard let id = Self.deviceID(for: uid), let device = Self.output(id, ldac: false),
              device.uid == uid, device.bluetoothAddress != nil else { return nil }
        return device
    }

    static func deviceID(for uid: String) -> AudioDeviceID? {
        var address = Self.defaultAddress
        address.mSelector = kAudioHardwarePropertyTranslateUIDToDevice
        var identifier = Unmanaged.passRetained(uid as CFString)
        defer { identifier.release() }
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout.size(ofValue: id))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout.size(ofValue: identifier)), &identifier, &size, &id) == noErr,
              id != 0 else { return nil }
        return id
    }

    func select(replacing previous: AudioDeviceID) -> Bool {
        guard !isLDAC, sameRoute(as: republished()), Self.defaultID == previous else { return false }
        var address = Self.defaultAddress
        var value = id
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
            UInt32(MemoryLayout.size(ofValue: value)), &value) == noErr
    }

    var bluetoothAddress: String? {
        guard uid.hasSuffix(":output") else { return nil }
        let value = uid.dropLast(7).replacingOccurrences(of: "-", with: ":").lowercased()
        guard BluetoothAddress.parse(Array(value.utf8)[...]) != nil else { return nil }
        return value
    }

    var connectedDevice: IOBluetoothDevice? {
        guard let device = pairedDevice, device.isConnected() else { return nil }
        return device
    }

    var pairedDevice: IOBluetoothDevice? {
        guard let address = bluetoothAddress else { return nil }
        let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        return devices.first { $0.addressString?.replacingOccurrences(of: "-", with: ":").lowercased() == address }
    }

    // Bluetooth publishes separate input and output objects for this pair.
    // Never mute a different microphone, even one with the same display name.
    func matchesMicrophone(_ input: BluetoothOutput) -> Bool {
        guard bluetoothAddress != nil, input.name == name else { return false }
        if id == input.id { return uid == input.uid }
        guard uid.hasSuffix(":output"), input.uid.hasSuffix(":input") else { return false }
        let device = uid.dropLast(7)
        return device.count == 17 && device == input.uid.dropLast(6)
    }

    struct Microphone: Equatable {
        let output: BluetoothOutput
        let input: AudioDeviceID
        let muted: Bool

        func toggle() -> Bool {
            guard output.isCurrent, output.microphone == self else { return false }
            var address = BluetoothOutput.muteAddress
            var value: UInt32 = muted ? 0 : 1
            return AudioObjectSetPropertyData(input, &address, 0, nil,
                        UInt32(MemoryLayout.size(ofValue: value)), &value) == noErr
        }
    }

    var microphone: Microphone? {
        guard bluetoothAddress != nil else { return nil }
        var input = AudioDeviceID(0)
        var address = Self.muteAddress
        var writable = DarwinBoolean(false)
        var value: UInt32 = 0
        guard Self.read(AudioObjectID(kAudioObjectSystemObject), Self.defaultInputAddress, into: &input),
              input != 0, let device = Self.output(input, ldac: false), matchesMicrophone(device),
              AudioObjectIsPropertySettable(input, &address, &writable) == noErr, writable.boolValue,
              Self.read(input, address, into: &value), value <= 1 else { return nil }
        return Microphone(output: self, input: input, muted: value == 1)
    }

    var volume: Float? {
        var address = Self.volumeAddress
        var writable = DarwinBoolean(false)
        var value: Float = 0
        guard AudioObjectIsPropertySettable(id, &address, &writable) == noErr, writable.boolValue,
              Self.read(id, address, into: &value), (0...1).contains(value) else { return nil }
        return value
    }

    func setVolume(_ volume: Float) -> Bool {
        guard (0...1).contains(volume), isCurrent else { return false }
        var value = volume
        var address = Self.volumeAddress
        return AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<Float>.size), &value) == noErr
    }
}

final class DeviceManager: ObservableObject {
    @Published var ldacActive = false {
        didSet { if oldValue != ldacActive { refresh() } }
    }
    @Published private(set) var output: BluetoothOutput?
    @Published private(set) var selectedID: AudioDeviceID?
    let devicesChanged = PassthroughSubject<Void, Never>()
    private var sleeping = false
    private var radioReady = false
    private var probeGeneration = 0
    private let discovery = DispatchQueue(label: "de.shyim.BudRelay.services", qos: .utility)

    func setBluetoothReady(_ ready: Bool) {
        guard ready != radioReady else { return }
        radioReady = ready
        if !ready, output?.canMonitor == true { output?.profile = DeviceProfile(services: []) }
        probeServices()
    }

    // Cached SDP can lag Core Audio at connection time. Keep IOBluetooth
    // off the main queue and discard late replies after a route/radio change.
    private func probeServices() {
        probeGeneration &+= 1
        let generation = probeGeneration
        guard radioReady, let target = output, target.bluetoothAddress != nil else { return }
        probe(target, generation: generation, attempt: 0)
    }

    private func probe(_ target: BluetoothOutput, generation: Int, attempt: Int) {
        guard generation == probeGeneration else { return }
        discovery.async { [weak self] in
            let profile = target.connectedDevice.map(DeviceProfile.detect(on:))
            DispatchQueue.main.async {
                guard let self, self.probeGeneration == generation,
                      target.sameRoute(as: self.output), target.isCurrent else { return }
                if let profile, let known = self.output?.profile {
                    let updated = known.adding(profile)
                    if updated != known {
                        self.output?.profile = updated
                        self.refresh()
                    }
                }
                if attempt < 2 && self.output?.hasSonyService != true {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(attempt + 1)) { [weak self] in
                        self?.probe(target, generation: generation, attempt: attempt + 1)
                    }
                }
            }
        }
    }

    func suspend(_ value: Bool) {
        sleeping = value
        refresh()
    }
    @Published private(set) var volume: Float?
    @Published private(set) var volumeError = false
    @Published private(set) var microphone: BluetoothOutput.Microphone?
    @Published private(set) var checkingMute = false
    @Published private(set) var muteError = false

    private lazy var listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
    private lazy var deviceListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        self?.refresh()
        if self?.output?.canMonitor == false { self?.probeServices() }
        self?.devicesChanged.send()
    }

    init() {
        var address = BluetoothOutput.defaultAddress
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        address = BluetoothOutput.defaultInputAddress
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        address.mSelector = kAudioHardwarePropertyDevices
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, deviceListener)
        refresh()
    }

    deinit {
        var address = BluetoothOutput.defaultAddress
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        address = BluetoothOutput.defaultInputAddress
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        address.mSelector = kAudioHardwarePropertyDevices
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, deviceListener)
        removeMuteListener()
        removeVolumeListener()
    }

    private func removeMuteListener() {
        if let microphone {
            var address = BluetoothOutput.muteAddress
            AudioObjectRemovePropertyListenerBlock(microphone.input, &address, .main, listener)
        }
    }

    private func removeVolumeListener() {
        if let output {
            var address = BluetoothOutput.volumeAddress
            AudioObjectRemovePropertyListenerBlock(output.id, &address, .main, listener)
        }
    }

    func refresh() {
        let current = sleeping ? nil : BluetoothOutput.current(ldac: ldacActive)
        let selected = sleeping ? nil : BluetoothOutput.defaultID
        if selectedID != selected { selectedID = selected }
        let sameOutput = current?.sameRoute(as: output) ?? (output == nil)
        if !sameOutput {
            removeVolumeListener()
            output = current
            probeServices()
            volumeError = false
            if let current {
                var address = BluetoothOutput.volumeAddress
                AudioObjectAddPropertyListenerBlock(current.id, &address, .main, listener)
            }
        }
        volume = current?.volume
        let mic = output?.microphone
        if mic?.input != microphone?.input {
            removeMuteListener()
            if let mic {
                var address = BluetoothOutput.muteAddress
                AudioObjectAddPropertyListenerBlock(mic.input, &address, .main, listener)
            }
        }
        if mic != microphone {
            microphone = mic
            muteError = false
        }
    }

    func toggleMute(_ target: BluetoothOutput.Microphone) {
        guard !ldacActive, output == target.output, microphone == target, !checkingMute else { return }
        guard target.toggle() else { refresh(); muteError = microphone == target; return }
        checkingMute = true
        // Some Bluetooth devices deliver the mute change asynchronously.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            self.refresh()
            self.muteError = self.microphone == target
            self.checkingMute = false
        }
    }

    func setVolume(_ value: Float, on target: BluetoothOutput) {
        guard target == output, target.isLDAC == ldacActive else { return }
        volumeError = !target.setVolume(value)
        refresh()
    }
}
