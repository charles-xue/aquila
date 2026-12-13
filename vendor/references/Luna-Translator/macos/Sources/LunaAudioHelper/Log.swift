import Foundation

/// stderr logger. stdout is reserved for the one-line JSON results of CLI
/// subcommands; in socket mode Electron forwards stderr to its own log.
enum Log {
    private static let lock = NSLock()
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func info(_ message: @autoclosure () -> String) { write("INFO", message()) }
    static func warn(_ message: @autoclosure () -> String) { write("WARN", message()) }
    static func error(_ message: @autoclosure () -> String) { write("ERROR", message()) }

    private static func write(_ level: String, _ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let line = "[LunaAudioHelper] \(formatter.string(from: Date())) \(level) \(message)\n"
        FileHandle.standardError.write(Data(line.utf8))
    }
}

/// Error carrying a stable machine-readable code for the wire.
struct HelperError: Error, CustomStringConvertible {
    let code: String
    let message: String

    var description: String { "\(code): \(message)" }

    static func osStatus(_ status: OSStatus, _ what: String) -> HelperError {
        HelperError(code: "coreaudio", message: "\(what) failed (OSStatus \(status))")
    }
}

func check(_ status: OSStatus, _ what: String) throws {
    if status != noErr { throw HelperError.osStatus(status, what) }
}
