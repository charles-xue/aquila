import Foundation

/// Uplink wire format shared with mobile (mobile/src/session/realtimeTransport.ts
/// UPLINK_FRAME_BYTES): PCM16LE mono 16 kHz, 80 ms per frame.
public enum UplinkFormat {
    public static let sampleRate = 16_000
    public static let frameMs = 80
    public static let frameSamples = sampleRate * frameMs / 1000 // 1280
    public static let frameBytes = frameSamples * 2 // 2560
}

/// Origin byte prefixed to every 0x02 uplink payload. 1/2 match the backend's
/// dual-source split byte (backend/server/server.go: inputOrigins[payload[0]-1]).
/// Every frame carries its real source, single-source capture included: the
/// consumer (Electron/page) decides whether to strip the byte for a
/// single-source WebSocket. There is deliberately no "single"/0 origin, so a
/// frame's meaning never depends on Electron's view of the active capture.
public enum AudioOrigin: UInt8, Sendable {
    case system = 1
    case microphone = 2

    public var name: String {
        switch self {
        case .system: return "system"
        case .microphone: return "microphone"
        }
    }
}

/// Re-chunks an arbitrary stream of PCM bytes into exact fixed-size frames.
/// Not thread-safe: own one per producer queue.
public struct FrameChunker {
    public let frameBytes: Int
    private var pending = Data()

    public init(frameBytes: Int = UplinkFormat.frameBytes) {
        precondition(frameBytes > 0, "frameBytes must be positive")
        self.frameBytes = frameBytes
    }

    public var pendingByteCount: Int { pending.count }

    /// Appends bytes and returns every complete frame now available, in order.
    public mutating func append(_ data: Data) -> [Data] {
        guard !data.isEmpty else { return [] }
        pending.append(data)
        guard pending.count >= frameBytes else { return [] }
        var frames: [Data] = []
        frames.reserveCapacity(pending.count / frameBytes)
        var offset = pending.startIndex
        while pending.endIndex - offset >= frameBytes {
            frames.append(Data(pending[offset ..< offset + frameBytes]))
            offset += frameBytes
        }
        pending = Data(pending[offset...]) // re-base indices to 0
        return frames
    }

    /// Returns the partial tail (if any) and empties the chunker. With
    /// `padWithSilence` the tail is zero-padded to a full frame so the wire
    /// never sees a short frame.
    public mutating func flush(padWithSilence: Bool = true) -> Data? {
        guard !pending.isEmpty else { return nil }
        var tail = pending
        pending = Data()
        if padWithSilence, tail.count < frameBytes {
            tail.append(Data(count: frameBytes - tail.count))
        }
        return tail
    }

    public mutating func reset() {
        pending = Data()
    }
}
