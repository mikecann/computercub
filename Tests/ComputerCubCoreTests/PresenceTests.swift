import XCTest
@testable import ComputerCubCore

final class PresenceTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_000_000)

    // A borrow from `at` to `at + seconds`, with the idle clock saying `idle` as it starts.
    func borrow(_ p: inout Presence, at: Date, idle: TimeInterval, seconds: TimeInterval = 2, backDuring: Bool = false) {
        let before = p.lastInput(idle: idle, now: at)
        p.borrowEnded(at: at.addingTimeInterval(seconds), humanBefore: before, backDuring: backDuring)
    }

    func testWithNoBorrowItsTheIdleClock() {
        let p = Presence()
        XCTAssertTrue(p.active(idle: 119, now: start))
        XCTAssertFalse(p.active(idle: 120, now: start))
    }

    // The 1 Dec 2026 bug: a --pointer click on an ordinary window ran while Mike sat
    // reading, and 8 s later, with the borrow's own events as the clock's last input, he
    // read as away, so the next mirror scroll took his pointer. The old logic counted
    // every borrow as proof he was away, which fails this.
    func testABorrowWhileHeWasHereDoesntMakeHimLookAway() {
        var p = Presence()
        // His last key was 10 s before the borrow.
        borrow(&p, at: start, idle: 10)
        // 8 s after it ended, the clock's last input is still the borrow's.
        XCTAssertTrue(p.active(idle: 8, now: start.addingTimeInterval(10)))
    }

    func testABorrowWhileHeWasAwayDoesntReadAsHimComingBack() {
        var p = Presence()
        borrow(&p, at: start, idle: 300)
        XCTAssertFalse(p.active(idle: 8, now: start.addingTimeInterval(10)))
    }

    // Borrows one after another while he's away keep counting.
    func testAChainOfBorrowsWhileHesAwayStaysAway() {
        var p = Presence()
        borrow(&p, at: start, idle: 300)
        borrow(&p, at: start.addingTimeInterval(10), idle: 8)
        XCTAssertFalse(p.active(idle: 3, now: start.addingTimeInterval(15)))
    }

    // Borrows made while he was still about don't keep him "here" after he's gone: it's
    // his last input that counts, not theirs (Gemini's review of the first fix).
    func testBorrowsDontKeepHimHereAfterHeLeft() {
        var p = Presence()
        // He leaves at start; a borrow at 100 s and another at 190 s.
        borrow(&p, at: start.addingTimeInterval(100), idle: 100)
        borrow(&p, at: start.addingTimeInterval(190), idle: 88)
        XCTAssertFalse(p.active(idle: 40, now: start.addingTimeInterval(232)))
    }

    func testInputWellAfterABorrowIsHim() {
        var p = Presence()
        borrow(&p, at: start, idle: 300)
        // He touched the Mac 5 s after the borrow ended.
        XCTAssertTrue(p.active(idle: 5, now: start.addingTimeInterval(12)))
    }

    // His keys held during the borrow, or an app of his brought forward, say he came back.
    func testComingBackDuringABorrowMeansHesHere() {
        var p = Presence()
        borrow(&p, at: start, idle: 300, backDuring: true)
        XCTAssertTrue(p.active(idle: 1, now: start.addingTimeInterval(3)))
    }
}
