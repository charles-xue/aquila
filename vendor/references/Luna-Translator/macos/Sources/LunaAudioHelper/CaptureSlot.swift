// 第7条: the ownership rules of SystemCapture's running stream, kept apart from ScreenCaptureKit so they can be
// tested with fake streams. One lock guards the stream, its handler and a generation that every start and
// abandon() bumps:
//  · a start takes its generation BEFORE it stops the previous stream, so a start abandoned while that stop hangs
//    can never install anything later (its generation is no longer current);
//  · a stop snapshots (stream, generation) first and, when its await finally returns, clears only if that is still
//    the installed stream of the same generation; a stop that hung past an abandon() and a newer start never wipes
//    the newer stream or handler.

import Foundation

final class CaptureSlot<Stream: AnyObject, Handler>: @unchecked Sendable {
    private let lock = NSLock()
    private var streamStorage: Stream?
    private var handlerStorage: Handler?
    private var generationStorage = 0

    var stream: Stream? { lock.lock(); defer { lock.unlock() }; return streamStorage }
    var handler: Handler? { lock.lock(); defer { lock.unlock() }; return handlerStorage }
    var generation: Int { lock.lock(); defer { lock.unlock() }; return generationStorage }

    /// A new start: every older start becomes stale.
    func beginStart() -> Int {
        lock.lock(); defer { lock.unlock() }
        generationStorage += 1
        return generationStorage
    }

    func isCurrent(_ generation: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return generationStorage == generation
    }

    /// Installs a started stream only while its start is still the current one.
    func install(_ stream: Stream, handler: Handler, generation: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard generationStorage == generation else { return false }
        streamStorage = stream
        handlerStorage = handler
        return true
    }

    /// What a stop is about to stop (and must later hand back to finishStop).
    func beginStop() -> (stream: Stream?, generation: Int) {
        lock.lock(); defer { lock.unlock() }
        return (streamStorage, generationStorage)
    }

    /// After the stop's await: clears the stream and handler only when nothing replaced or abandoned them
    /// meanwhile. true = this stop still owned the slot (the caller may reset its per-stream state).
    @discardableResult
    func finishStop(_ stopped: Stream?, generation: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard generationStorage == generation, streamStorage === stopped else { return false }
        streamStorage = nil
        handlerStorage = nil
        return true
    }

    /// A start or stop that did not finish in time: bumps the generation and hands back the dropped stream.
    func abandon() -> Stream? {
        lock.lock(); defer { lock.unlock() }
        generationStorage += 1
        let dropped = streamStorage
        streamStorage = nil
        handlerStorage = nil
        return dropped
    }

    /// The stream stopped on its own: forget it, unless it was already replaced. true = it was the current one.
    func clearIfCurrent(_ stream: Stream) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard streamStorage === stream else { return false }
        streamStorage = nil
        handlerStorage = nil
        return true
    }
}
