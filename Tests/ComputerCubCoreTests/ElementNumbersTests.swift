import XCTest
@testable import ComputerCubCore

final class ElementNumbersTests: XCTestCase {
    // The 1 Dec 2026 bug: Desktop kept the reservation at 0 until the first element ref,
    // so saving a new window ref first wrote 0, and the run after next handed out e1
    // again while agents still held refs up to e1302. That old logic fails this.
    func testWhatsSavedBeforeAnyElementKeepsTheNumbersLoaded() {
        let run = ElementNumbers(saved: 1302)
        XCTAssertGreaterThanOrEqual(run.reserved, 1302)
        var after = ElementNumbers(saved: run.reserved)
        XCTAssertGreaterThanOrEqual(after.mint().number, 1302)
    }

    func testANewRunStartsPastTheLastAndKnowsOlderRefsAreStale() {
        var n = ElementNumbers(saved: 1302)
        XCTAssertEqual(n.first, 1302)
        XCTAssertEqual(n.mint().number, 1302)
        XCTAssertEqual(n.mint().number, 1303)
    }

    func testReservesInBlocksAndWhatsSavedCoversEveryNumber() {
        var n = ElementNumbers()
        var saves = 0, highest = 0
        for _ in 0..<1200 {
            let (number, save) = n.mint()
            if save { saves += 1 }
            highest = number
            XCTAssertGreaterThan(n.reserved, highest)
        }
        XCTAssertEqual(highest, 1200)
        XCTAssertLessThanOrEqual(saves, 3)
    }
}
