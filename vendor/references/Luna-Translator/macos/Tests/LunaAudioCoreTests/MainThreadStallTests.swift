@testable import LunaAudioCore
import XCTest

/// #4 main-thread watchdog thresholds (pure part; the timers live in LunaAudioHelper).
final class MainThreadStallTests: XCTestCase {
    func testWarnOnceThenAbortOnce() {
        var detector = MainThreadStallDetector()
        XCTAssertNil(detector.check(now: 100, lastBeat: 99.5, armed: true))
        XCTAssertNil(detector.check(now: 102.9, lastBeat: 100, armed: true), "2.9 s is fine")
        XCTAssertEqual(detector.check(now: 103, lastBeat: 100, armed: true), .warn(stalled: 3))
        XCTAssertNil(detector.check(now: 105, lastBeat: 100, armed: true), "one WARN per stall")
        XCTAssertEqual(detector.check(now: 108, lastBeat: 100, armed: true), .abort(stalled: 8))
        XCTAssertNil(detector.check(now: 120, lastBeat: 100, armed: true), "abort is reported once")
        XCTAssertTrue(detector.aborted)
    }

    func testRecoveryIsReportedAndRearms() {
        var detector = MainThreadStallDetector()
        XCTAssertEqual(detector.check(now: 4, lastBeat: 0, armed: true), .warn(stalled: 4))
        XCTAssertEqual(detector.check(now: 6, lastBeat: 0, armed: true), nil)
        XCTAssertEqual(detector.check(now: 7, lastBeat: 6.8, armed: true), .recovered(stalled: 6))
        XCTAssertEqual(detector.check(now: 11, lastBeat: 7.5, armed: true), .warn(stalled: 3.5), "a new stall warns again")
    }

    func testNothingWhileDisarmed() {
        var detector = MainThreadStallDetector()
        XCTAssertNil(detector.check(now: 60, lastBeat: 0, armed: false), "nothing visible: never aborts")
        XCTAssertFalse(detector.aborted)
        XCTAssertEqual(detector.check(now: 4, lastBeat: 0, armed: true), .warn(stalled: 4))
        XCTAssertNil(detector.check(now: 5, lastBeat: 0, armed: false))
        XCTAssertFalse(detector.warned, "disarming forgets the pending warning")
    }

    func testResetAfterWake() {
        var detector = MainThreadStallDetector()
        XCTAssertEqual(detector.check(now: 4, lastBeat: 0, armed: true), .warn(stalled: 4))
        detector.reset()
        XCTAssertFalse(detector.warned)
        XCTAssertNil(detector.check(now: 4.5, lastBeat: 4, armed: true))
    }
}
