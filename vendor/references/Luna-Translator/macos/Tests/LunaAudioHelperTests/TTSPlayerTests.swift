import Foundation
@testable import LunaAudioHelper
import XCTest

final class TTSPlayerTests: XCTestCase {
    /// PCM16LE silence of `ms` milliseconds at `rate`.
    private func silence(ms: Int, rate: Int) -> Data { Data(count: rate * ms / 1000 * 2) }

    func testChangingInputRateKeepsQueuedAudio() throws {
        let player = TTSPlayer(sampleRate: 24_000)
        defer { player.shutdown() }
        player.setVolume(0)
        player.enqueue(pcm16: silence(ms: 400, rate: 24_000))
        let first = player.queuedMs
        try XCTSkipIf(first == 0, "audio engine could not start (no output device?)")
        // A segment at another rate must queue behind the first one, not replace it.
        player.setSampleRate(16_000)
        player.enqueue(pcm16: silence(ms: 400, rate: 16_000))
        player.setSampleRate(22_050) // non-integer resampling ratio
        player.enqueue(pcm16: silence(ms: 400, rate: 22_050))
        XCTAssertEqual(player.sampleRate, 22_050)
        let all = player.queuedMs
        // Nothing dropped by the rate changes or by the resampler (±a few ms of rounding).
        XCTAssertGreaterThanOrEqual(all, first + 790, "queued \(first) ms, then \(all) ms after two rate changes")
        // Only an explicit clear drops the queue.
        player.clear()
        XCTAssertEqual(player.queuedMs, 0)
    }
}

final class AudioDeviceKindTests: XCTestCase {
    /// Smoke test against this machine's real devices: every listed output is
    /// alive and gets a kind (printed for the log), and the default output
    /// can be watched without error.
    func testCurrentOutputsAreClassified() throws {
        let outputs = AudioDevices.outputs()
        try XCTSkipIf(outputs.isEmpty, "no output devices")
        for device in outputs {
            let kind = AudioDevices.listeningKind(of: device.id)
            print("output \(device.uid) [\(device.transport)] \(device.name): \(kind.rawValue), alive=\(AudioDevices.isAlive(device.id))")
            XCTAssertTrue(AudioDevices.isAlive(device.id))
        }
        let queue = DispatchQueue(label: "test.devices")
        let monitor = DeviceMonitor(queue: queue) {}
        queue.sync {
            monitor.watch(device: AudioDevices.defaultOutputID())
            monitor.watch(device: 0)
            monitor.stop()
        }
    }
}
