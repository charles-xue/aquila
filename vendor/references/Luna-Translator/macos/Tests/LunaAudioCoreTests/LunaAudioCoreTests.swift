import Foundation
@testable import LunaAudioCore
import XCTest

final class FrameChunkerTests: XCTestCase {
    func testUplinkFrameSizeMatchesMobile() {
        XCTAssertEqual(UplinkFormat.frameBytes, 2560)
        XCTAssertEqual(UplinkFormat.frameSamples, 1280)
    }

    func testEmitsExactFramesAcrossIrregularChunksInOrder() {
        var chunker = FrameChunker()
        let source = Data((0 ..< 10_000).map { UInt8($0 % 251) })
        var emitted: [Data] = []
        var offset = 0
        // Irregular producer sizes, like AVAudioConverter output (e.g. 341, 160, 3000 bytes).
        for size in [341, 160, 3000, 1, 2559, 2560, 1379].cycled(until: source.count) {
            let end = min(source.count, offset + size)
            emitted += chunker.append(source.subdata(in: offset ..< end))
            offset = end
            if offset == source.count { break }
        }
        XCTAssertEqual(emitted.count, 10_000 / 2560)
        XCTAssertTrue(emitted.allSatisfy { $0.count == 2560 })
        XCTAssertEqual(emitted.reduce(Data(), +), source.prefix(emitted.count * 2560))
        XCTAssertEqual(chunker.pendingByteCount, 10_000 % 2560)
        // Emitted frames are standalone (0-based indices), safe to slice.
        XCTAssertEqual(emitted[1].startIndex, 0)
    }

    func testFlushPadsTailWithSilenceAndEmpties() {
        var chunker = FrameChunker(frameBytes: 8)
        XCTAssertEqual(chunker.append(Data([1, 2, 3])), [])
        XCTAssertEqual(chunker.flush(), Data([1, 2, 3, 0, 0, 0, 0, 0]))
        XCTAssertNil(chunker.flush())
        _ = chunker.append(Data([9, 9]))
        XCTAssertEqual(chunker.flush(padWithSilence: false), Data([9, 9]))
    }

    func testLargeAppendYieldsMultipleFrames() {
        var chunker = FrameChunker(frameBytes: 4)
        let frames = chunker.append(Data(0 ..< 10))
        XCTAssertEqual(frames, [Data([0, 1, 2, 3]), Data([4, 5, 6, 7])])
        XCTAssertEqual(chunker.pendingByteCount, 2)
    }
}

final class IPCCodecTests: XCTestCase {
    func testEncodeLayoutIsBigEndianPayloadLengthThenType() {
        let frame = IPCCodec.encode(type: 0x03, payload: Data([0xAA, 0xBB, 0xCC]))
        XCTAssertEqual(Array(frame), [0, 0, 0, 3, 0x03, 0xAA, 0xBB, 0xCC])
        let big = IPCCodec.encode(type: 0x01, payload: Data(count: 0x0102))
        XCTAssertEqual(Array(big.prefix(5)), [0, 0, 0x01, 0x02, 0x01])
    }

    func testAudioFrameCarriesOriginByte() {
        let pcm = Data(repeating: 7, count: UplinkFormat.frameBytes)
        let frame = IPCCodec.encodeAudio(origin: .microphone, pcm: pcm)
        XCTAssertEqual(frame.count, 5 + 1 + 2560)
        XCTAssertEqual(Array(frame.prefix(6)), [0, 0, 0x0A, 0x01, 0x02, 2]) // 2561 = 0x0A01
    }

    func testOriginsAreOnlyTheBackendSourceBytes() {
        // No "single"/0 origin: every uplink frame names its real source.
        XCTAssertNil(AudioOrigin(rawValue: 0))
        XCTAssertEqual(AudioOrigin(rawValue: 1), .system)
        XCTAssertEqual(AudioOrigin(rawValue: 2), .microphone)
        XCTAssertEqual(AudioOrigin.microphone.name, "microphone")
    }

    func testDecoderHandlesSplitAndCoalescedReads() throws {
        let a = IPCCodec.encodeControl(["cmd": "ping", "id": 1])
        let b = IPCCodec.encode(.playback, payload: Data([1, 2, 3, 4]))
        let c = IPCCodec.encode(.control, payload: Data())
        let stream = a + b + c
        // Byte-at-a-time must yield the same messages as one big read.
        var slow = IPCFrameDecoder()
        var slowMessages: [IPCMessage] = []
        for byte in stream { slowMessages += try slow.feed(Data([byte])) }
        var fast = IPCFrameDecoder()
        let fastMessages = try fast.feed(stream)
        XCTAssertEqual(slowMessages, fastMessages)
        XCTAssertEqual(fastMessages.map(\.type), [0x01, 0x03, 0x01])
        XCTAssertEqual(fastMessages[1].payload, Data([1, 2, 3, 4]))
        XCTAssertEqual(fastMessages[2].payload, Data())
        XCTAssertEqual(fast.pendingByteCount, 0)
        let json = try JSONSerialization.jsonObject(with: fastMessages[0].payload) as? [String: Any]
        XCTAssertEqual(json?["cmd"] as? String, "ping")
    }

    func testDecoderKeepsPartialFrameUntilComplete() throws {
        var decoder = IPCFrameDecoder()
        let frame = IPCCodec.encode(.playback, payload: Data(count: 100))
        XCTAssertEqual(try decoder.feed(frame.prefix(50)), [])
        XCTAssertEqual(decoder.pendingByteCount, 50)
        XCTAssertEqual(try decoder.feed(frame.dropFirst(50)).count, 1)
    }

    func testDecoderRejectsOversizedLength() {
        var decoder = IPCFrameDecoder()
        XCTAssertThrowsError(try decoder.feed(Data([0xFF, 0xFF, 0xFF, 0xFF, 0x01]))) { error in
            XCTAssertEqual(error as? IPCCodecError, .payloadTooLarge(0xFFFF_FFFF))
        }
    }
}

final class ControlParserTests: XCTestCase {
    private func parse(_ json: String) throws -> ControlRequest {
        try ControlParser.parse(Data(json.utf8))
    }

    func testCanonicalAndAliasCommands() throws {
        XCTAssertEqual(try parse(#"{"cmd":"start","source":"dual","inputDevice":"X","excludePids":[12,34]}"#).command,
                       .start(source: .dual, inputDevice: "X", excludePids: [12, 34]))
        XCTAssertEqual(try parse(#"{"cmd":"startCapture","source":"microphone"}"#).command,
                       .start(source: .mic, inputDevice: nil, excludePids: []))
        XCTAssertEqual(try parse(#"{"cmd":"start","source":"both"}"#).command,
                       .start(source: .dual, inputDevice: nil, excludePids: []))
        XCTAssertEqual(try parse(#"{"cmd":"startCapture","source":"microphone","echoCancellation":true}"#).command,
                       .start(source: .mic, inputDevice: nil, excludePids: [], echoCancellation: true))
        XCTAssertEqual(try parse(#"{"cmd":"startCapture","source":"microphone","echoCancellation":false}"#).command,
                       .start(source: .mic, inputDevice: nil, excludePids: [], echoCancellation: false))
        XCTAssertEqual(try parse(#"{"cmd":"startCapture","source":"microphone","echoCancellation":"yes"}"#).command,
                       .start(source: .mic, inputDevice: nil, excludePids: [], echoCancellation: false))
        XCTAssertEqual(try parse(#"{"cmd":"play","sampleRate":24000}"#).command, .play(sampleRate: 24000, volume: nil))
        XCTAssertEqual(try parse(#"{"cmd":"setPlaybackFormat","sampleRate":16000}"#).command, .play(sampleRate: 16000, volume: nil))
        XCTAssertEqual(try parse(#"{"cmd":"setOutputDevice","deviceId":null}"#).command, .setOutput(device: nil))
        XCTAssertEqual(try parse(#"{"cmd":"setOutput","device":"BuiltInSpeakerDevice"}"#).command, .setOutput(device: "BuiltInSpeakerDevice"))
        XCTAssertEqual(try parse(#"{"cmd":"stopCapture"}"#).command, .stop)
        XCTAssertEqual(try parse(#"{"cmd":"clearPlayback","id":7}"#).id as? Int, 7)
    }

    func testRejectsBadInput() {
        XCTAssertThrowsError(try parse("[1]")) { XCTAssertEqual(($0 as? ControlParseError)?.code, "bad_json") }
        XCTAssertThrowsError(try parse(#"{"cmd":"explode"}"#)) { XCTAssertEqual(($0 as? ControlParseError)?.code, "unknown_command") }
        XCTAssertThrowsError(try parse(#"{"cmd":"start","source":"camera"}"#))
        XCTAssertThrowsError(try parse(#"{"cmd":"play","sampleRate":5}"#))
    }
}

final class DSPTests: XCTestCase {
    func testToneRatioSeparatesToneFromOtherAudio() {
        let tone = DSP.sine(frequency: 1000, sampleRate: 16000, seconds: 1, amplitude: 0.3)
        XCTAssertGreaterThan(DSP.toneRatio(tone, sampleRate: 16000, frequency: 1000), 0.95)
        let other = DSP.sine(frequency: 440, sampleRate: 16000, seconds: 1, amplitude: 0.3)
        XCTAssertLessThan(DSP.toneRatio(other, sampleRate: 16000, frequency: 1000), 0.01)
        let mixed = zip(tone, other).map { Int16(Int($0) / 2 + Int($1) / 2) }
        XCTAssertEqual(DSP.toneRatio(mixed, sampleRate: 16000, frequency: 1000), 0.5, accuracy: 0.05)
        XCTAssertEqual(DSP.toneRatio([Int16](repeating: 0, count: 16000), sampleRate: 16000, frequency: 1000), 0)
    }

    func testWAVRoundTripAndPCMConversion() {
        let samples: [Int16] = [0, 1, -1, .max, .min, 1234]
        let pcm = DSP.pcm16Data(samples)
        XCTAssertEqual(DSP.int16Samples(pcm), samples)
        let wav = WAV.pcm16Mono(sampleRate: 16000, pcm: pcm)
        XCTAssertEqual(wav.count, 44 + pcm.count)
        let parsed = WAV.parsePCM16Mono(wav)
        XCTAssertEqual(parsed?.sampleRate, 16000)
        XCTAssertEqual(parsed?.pcm, pcm)
    }
}

private extension Array {
    /// Repeats the array until the running sum of elements could cover `total` (test helper).
    func cycled(until total: Int) -> [Element] where Element == Int {
        var out: [Int] = []
        var sum = 0
        while sum < total {
            for value in self {
                out.append(value)
                sum += value
            }
        }
        return out
    }
}
