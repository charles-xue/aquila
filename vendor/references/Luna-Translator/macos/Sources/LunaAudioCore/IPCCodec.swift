import Foundation

/// Frame types on the helper <-> Electron Unix socket. See PROTOCOL.md.
public enum IPCMessageType: UInt8, Sendable {
    case control = 0x01 // UTF-8 JSON object, both directions
    case audio = 0x02 // helper -> main: [origin u8] + PCM16LE 16 kHz mono
    case playback = 0x03 // main -> helper: PCM16LE mono at the current playback rate
}

public struct IPCMessage: Equatable, Sendable {
    public var type: UInt8
    public var payload: Data

    public init(type: UInt8, payload: Data) {
        self.type = type
        self.payload = payload
    }
}

public enum IPCCodecError: Error, Equatable {
    case payloadTooLarge(Int)
}

/// frame = length:u32be | type:u8 | payload[length]
/// `length` counts payload bytes only (the type byte is not included).
public enum IPCCodec {
    public static let headerBytes = 5
    /// Guard against a corrupt length prefix allocating unbounded memory.
    public static let maxPayloadBytes = 8 * 1024 * 1024

    public static func encode(type: UInt8, payload: Data) -> Data {
        precondition(payload.count <= maxPayloadBytes, "payload too large")
        let length = UInt32(payload.count)
        var out = Data(capacity: headerBytes + payload.count)
        out.append(UInt8((length >> 24) & 0xFF))
        out.append(UInt8((length >> 16) & 0xFF))
        out.append(UInt8((length >> 8) & 0xFF))
        out.append(UInt8(length & 0xFF))
        out.append(type)
        out.append(payload)
        return out
    }

    public static func encode(_ type: IPCMessageType, payload: Data) -> Data {
        encode(type: type.rawValue, payload: payload)
    }

    public static func encodeAudio(origin: AudioOrigin, pcm: Data) -> Data {
        var payload = Data(capacity: 1 + pcm.count)
        payload.append(origin.rawValue)
        payload.append(pcm)
        return encode(.audio, payload: payload)
    }

    public static func encodeControl(_ object: [String: Any]) -> Data {
        encode(.control, payload: JSONLine.data(object))
    }
}

/// Incremental decoder: feed arbitrary socket reads, get whole frames back.
public struct IPCFrameDecoder {
    private var buffer = Data()

    public init() {}

    public var pendingByteCount: Int { buffer.count }

    public mutating func feed(_ chunk: Data) throws -> [IPCMessage] {
        buffer.append(chunk)
        var messages: [IPCMessage] = []
        var offset = buffer.startIndex
        while buffer.endIndex - offset >= IPCCodec.headerBytes {
            let length = Int(buffer[offset]) << 24 | Int(buffer[offset + 1]) << 16
                | Int(buffer[offset + 2]) << 8 | Int(buffer[offset + 3])
            if length > IPCCodec.maxPayloadBytes {
                buffer = Data()
                throw IPCCodecError.payloadTooLarge(length)
            }
            let end = offset + IPCCodec.headerBytes + length
            if buffer.endIndex < end { break }
            let type = buffer[offset + 4]
            messages.append(IPCMessage(type: type, payload: Data(buffer[(offset + IPCCodec.headerBytes) ..< end])))
            offset = end
        }
        if offset != buffer.startIndex {
            buffer = Data(buffer[offset...])
        }
        return messages
    }
}

/// Compact, key-sorted JSON (one line) for control frames and CLI output.
public enum JSONLine {
    public static func data(_ object: [String: Any]) -> Data {
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        if JSONSerialization.isValidJSONObject(object),
           let data = try? JSONSerialization.data(withJSONObject: object, options: options) {
            return data
        }
        return Data(#"{"event":"error","code":"internal","message":"unserializable JSON"}"#.utf8)
    }

    public static func string(_ object: [String: Any]) -> String {
        String(decoding: data(object), as: UTF8.self)
    }
}
