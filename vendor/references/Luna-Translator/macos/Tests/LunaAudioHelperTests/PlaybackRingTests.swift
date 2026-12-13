import Foundation
@testable import LunaAudioHelper
import LunaAudioCore
import XCTest

/// The VPIO speaker-element FIFO (no audio device needed).
final class PlaybackRingTests: XCTestCase {
    private func tone(ms: Int, rate: Int, amplitude: Double = 0.5) -> Data {
        DSP.pcm16Data(DSP.sine(frequency: 440, sampleRate: Double(rate), seconds: Double(ms) / 1000, amplitude: amplitude))
    }

    func testResamplesQueuesAndZeroPads() {
        let ring = PlaybackRing(sampleRate: 48_000, seconds: 2)
        ring.setInputRate(24_000)
        ring.enqueue(pcm16: tone(ms: 200, rate: 24_000))
        XCTAssertEqual(Double(ring.queuedMs), 200, accuracy: 5)

        var out = [Float](repeating: 1, count: 48_000)
        out.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, count: $0.count) }
        XCTAssertEqual(ring.queuedMs, 0)
        XCTAssertGreaterThan(out[1000 ..< 8000].map(abs).max() ?? 0, 0.3)
        XCTAssertEqual(out[20_000 ..< 48_000].map(abs).max() ?? 1, 0) // ran dry: silence, not stale samples
    }

    func testVolumeClearAndDrain() {
        let ring = PlaybackRing(sampleRate: 48_000, seconds: 2, inputRate: 48_000)
        ring.setVolume(0.5)
        ring.append([Float](repeating: 0.8, count: 480))
        var out = [Float](repeating: 0, count: 240)
        out.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, count: $0.count) }
        XCTAssertEqual(out[0], 0.4, accuracy: 1e-6)
        XCTAssertEqual(ring.drain().count, 240) // drain is unscaled and empties the ring
        XCTAssertEqual(ring.queuedMs, 0)
        ring.append([Float](repeating: 0.1, count: 4800))
        ring.clear()
        XCTAssertEqual(ring.queuedMs, 0)
    }

    func testOverflowDropsOldest() {
        let ring = PlaybackRing(sampleRate: 1000, seconds: 1, inputRate: 1000)
        ring.append((0 ..< 1500).map { Float($0) })
        XCTAssertEqual(ring.queuedMs, 1000)
        XCTAssertEqual(ring.drain().first, 500)
    }

    func testOddByteCarriesAcrossChunks() {
        let ring = PlaybackRing(sampleRate: 48_000, seconds: 1, inputRate: 48_000)
        let pcm = DSP.pcm16Data([Int16](repeating: 16384, count: 3))
        ring.enqueue(pcm16: pcm.prefix(3))
        ring.enqueue(pcm16: pcm.suffix(3))
        let samples = ring.drain()
        XCTAssertEqual(samples.count, 3)
        XCTAssertEqual(samples.allSatisfy { abs($0 - 0.5) < 1e-6 }, true)
    }
}
