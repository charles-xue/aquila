// Device enumeration / UID lookup, derived from SaySo AudioDeviceManager.swift
// (stripped of EventBus/Config/Bluetooth heuristics; adds output devices).

import CoreAudio
import Foundation
import LunaAudioCore

struct AudioDeviceInfo {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: String
    let inputChannels: Int
    let outputChannels: Int

    /// `listening` (outputs only): "headphones" | "speakers" | "unknown" (OutputRoutePolicy.classify),
    /// so the page can tell built-in speakers from the headphone jack on the same transport.
    func json(isDefault: Bool, listening: OutputListeningKind? = nil) -> [String: Any] {
        var out: [String: Any] = ["uid": uid, "name": name, "transport": transport, "isDefault": isDefault,
                                  "channels": inputChannels > 0 ? inputChannels : outputChannels]
        if let listening { out["listening"] = listening.rawValue }
        return out
    }
}

enum AudioDevices {
    static func all() -> [AudioDeviceInfo] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard let uid = stringProperty(id, kAudioDevicePropertyDeviceUID),
                  let name = stringProperty(id, kAudioDevicePropertyDeviceNameCFString),
                  // Transient private aggregates (e.g. created by AVAudioEngine/other apps) are noise.
                  !uid.hasPrefix("CADefaultDeviceAggregate")
            else { return nil }
            return AudioDeviceInfo(
                id: id, uid: uid, name: name, transport: transportName(id),
                inputChannels: channelCount(id, scope: kAudioObjectPropertyScopeInput),
                outputChannels: channelCount(id, scope: kAudioObjectPropertyScopeOutput)
            )
        }
    }

    static func inputs() -> [AudioDeviceInfo] { all().filter { $0.inputChannels > 0 } }
    static func outputs() -> [AudioDeviceInfo] { all().filter { $0.outputChannels > 0 } }

    static func defaultInputID() -> AudioDeviceID { defaultDevice(kAudioHardwarePropertyDefaultInputDevice) }
    static func defaultOutputID() -> AudioDeviceID { defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        all().first { $0.uid == uid }?.id
    }

    static func uid(of id: AudioDeviceID) -> String? {
        stringProperty(id, kAudioDevicePropertyDeviceUID)
    }

    /// Headphones vs speakers right now (see OutputRoutePolicy.classify). On
    /// devices whose headphone jack and speakers are one CoreAudio device
    /// (Intel Macs, some USB interfaces) this changes with the jack.
    static func listeningKind(of id: AudioDeviceID) -> OutputListeningKind {
        OutputRoutePolicy.classify(
            transport: transportName(id),
            name: stringProperty(id, kAudioDevicePropertyDeviceNameCFString) ?? "",
            dataSource: uint32Property(id, kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput),
            jackConnected: uint32Property(id, kAudioDevicePropertyJackIsConnected, scope: kAudioObjectPropertyScopeOutput).map { $0 != 0 }
        )
    }

    /// `kAudioDevicePropertyDeviceIsAlive`; true when the property cannot be read.
    static func isAlive(_ id: AudioDeviceID) -> Bool {
        uint32Property(id, kAudioDevicePropertyDeviceIsAlive, scope: kAudioObjectPropertyScopeGlobal).map { $0 != 0 } ?? true
    }

    static func listJSON() -> [String: Any] {
        let defaultIn = defaultInputID()
        let defaultOut = defaultOutputID()
        return [
            "inputs": inputs().map { $0.json(isDefault: $0.id == defaultIn) },
            "outputs": outputs().map { $0.json(isDefault: $0.id == defaultOut, listening: listeningKind(of: $0.id)) },
            "defaultInput": uid(of: defaultIn) ?? NSNull(),
            "defaultOutput": uid(of: defaultOut) ?? NSNull(),
        ]
    }

    // MARK: - CoreAudio property helpers

    private static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return id
    }

    private static func uint32Property(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector,
                                       scope: AudioObjectPropertyScope) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(id, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func stringProperty(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
              let string = value?.takeRetainedValue()
        else { return nil }
        return string as String
    }

    private static func channelCount(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration, mScope: scope, mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, list) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(list).reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func transportName(_ id: AudioDeviceID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var type: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &type) == noErr else { return "unknown" }
        switch type {
        case kAudioDeviceTransportTypeBuiltIn: return "built_in"
        case kAudioDeviceTransportTypeBluetooth: return "bluetooth"
        case kAudioDeviceTransportTypeBluetoothLE: return "bluetooth_le"
        case kAudioDeviceTransportTypeUSB: return "usb"
        case kAudioDeviceTransportTypeAggregate: return "aggregate"
        case kAudioDeviceTransportTypeVirtual: return "virtual"
        case kAudioDeviceTransportTypeHDMI: return "hdmi"
        case kAudioDeviceTransportTypeDisplayPort: return "displayport"
        case kAudioDeviceTransportTypeAirPlay: return "airplay"
        default: return "unknown"
        }
    }
}
