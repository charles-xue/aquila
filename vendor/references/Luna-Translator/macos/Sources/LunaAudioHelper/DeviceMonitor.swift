// CoreAudio system-object listeners: device list, default input and default
// output changes, plus (optionally, `watch`) one device's liveness, data
// source and jack state. Notifications arrive in bursts, so they are
// coalesced (`debounce`) and delivered once on the caller's queue.

import CoreAudio
import Foundation

final class DeviceMonitor: @unchecked Sendable {
    private let queue: DispatchQueue
    private let debounce: TimeInterval
    private let onChange: () -> Void
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var pending: DispatchWorkItem?
    private var watched: (device: AudioObjectID, listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)])?

    /// Per-device properties that change without the device list or the
    /// defaults changing: a device dying in place, and the headphone jack on a
    /// device that also drives the speakers (Intel Macs, some USB interfaces).
    static let deviceProperties: [(AudioObjectPropertySelector, AudioObjectPropertyScope)] = [
        (kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal),
        (kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput),
        (kAudioDevicePropertyJackIsConnected, kAudioObjectPropertyScopeOutput),
    ]

    static let selectors: [AudioObjectPropertySelector] = [
        kAudioHardwarePropertyDevices,
        kAudioHardwarePropertyDefaultInputDevice,
        kAudioHardwarePropertyDefaultOutputDevice,
    ]

    /// `onChange` runs on `queue`, at most once per `debounce` burst.
    init(queue: DispatchQueue, debounce: TimeInterval = 0.25, onChange: @escaping () -> Void) {
        self.queue = queue
        self.debounce = debounce
        self.onChange = onChange
    }

    deinit { stop() }

    func start() {
        guard listeners.isEmpty else { return }
        for selector in Self.selectors {
            var address = AudioObjectPropertyAddress(
                mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
            )
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.schedule() }
            let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
            if status == noErr {
                listeners.append((address, block))
            } else {
                Log.warn("device monitor: listener \(selector) failed (OSStatus \(status))")
            }
        }
    }

    /// Also reports changes of `device`'s liveness / data source / jack
    /// (replacing the previously watched device; 0 = none). Call on `queue`.
    func watch(device: AudioObjectID) {
        guard watched?.device != device else { return }
        unwatch()
        guard device != 0 else { return }
        var added: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
        for (selector, scope) in Self.deviceProperties {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectHasProperty(device, &address) else { continue }
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.schedule() }
            let status = AudioObjectAddPropertyListenerBlock(device, &address, queue, block)
            if status == noErr {
                added.append((address, block))
            } else {
                Log.warn("device monitor: device \(device) listener \(selector) failed (OSStatus \(status))")
            }
        }
        watched = (device, added)
    }

    private func unwatch() {
        guard let watched else { return }
        for (address, block) in watched.listeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(watched.device, &address, queue, block)
        }
        self.watched = nil
    }

    func stop() {
        unwatch()
        for (address, block) in listeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
        }
        listeners.removeAll()
        pending?.cancel()
        pending = nil
    }

    /// Runs on `queue` (CoreAudio calls the block there).
    private func schedule() {
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.onChange()
        }
        pending = item
        queue.asyncAfter(deadline: .now() + debounce, execute: item)
    }
}
