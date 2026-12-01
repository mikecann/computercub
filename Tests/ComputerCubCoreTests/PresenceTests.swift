import XCTest
@testable import ComputerCubCore

final class PresenceTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_000_000)

    func testWithNoBorrowItsTheIdleClock() {
        let p = Presence()
        XCTAssertTrue(p.active(idle: 119, now: start))
        XCTAssertFalse(p.active(idle: 120, now: start))
    }

    // The 1 Dec 2026 bug: a --pointer click on an ordinary window ran while Mike sat
    // reading, and 8 s later, with the borrow's own events as the clock's last input, he
    // read as away, so the next mirror scroll took his pointer. The old logic set
    // lastBorrow after every borrow whatever he was doing as it started, which fails this.
    func testABorrowThatStartedWhileHeWasActiveDoesntMakeHimLookAway() {
        var p = Presence()
        // His last key was 10 s before the borrow.
        let away = !p.active(idle: 10, now: start)
        XCTAssertFalse(away)
        let end = start.addingTimeInterval(2)
        p.borrowEnded(at: end, awayAtStart: away)
        XCTAssertNil(p.lastBorrow)
        XCTAssertTrue(p.active(idle: 8, now: end.addingTimeInterval(8)))
    }

    func testABorrowWhileHeWasAwayDoesntReadAsHimComingBack() {
        var p = Presence()
        let away = !p.active(idle: 300, now: start)
        XCTAssertTrue(away)
        p.borrowEnded(at: start.addingTimeInterval(2), awayAtStart: away)
        // The borrow's own events reset the idle clock (last input at 1 s): still away.
        XCTAssertFalse(p.active(idle: 9, now: start.addingTimeInterval(10)))
    }

    // Borrows one after another while he's away keep counting.
    func testAChainOfBorrowsWhileHesAwayStaysAway() {
        var p = Presence()
        p.borrowEnded(at: start, awayAtStart: true)
        let away = !p.active(idle: 9, now: start.addingTimeInterval(10))
        XCTAssertTrue(away)
        p.borrowEnded(at: start.addingTimeInterval(12), awayAtStart: away)
        XCTAssertFalse(p.active(idle: 3, now: start.addingTimeInterval(15)))
    }

    func testInputWellAfterABorrowIsHim() {
        var p = Presence()
        p.borrowEnded(at: start, awayAtStart: true)
        // He touched the Mac 5 s after the borrow ended.
        XCTAssertTrue(p.active(idle: 5, now: start.addingTimeInterval(10)))
    }

    // His keys held during the borrow say he came back while it ran.
    func testTypingDuringABorrowMeansHesBack() {
        var p = Presence()
        p.borrowEnded(at: start, awayAtStart: true, typedDuring: true)
        XCTAssertTrue(p.active(idle: 1, now: start.addingTimeInterval(1)))
    }
}
