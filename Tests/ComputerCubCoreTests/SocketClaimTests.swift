import XCTest
@testable import ComputerCubCore

final class SocketClaimTests: XCTestCase {
    // The old listen() unlinked the socket whatever answered on it, which fails this.
    func testALiveServiceKeepsItsSocket() {
        var asked = 0, pauses = 0
        XCTAssertFalse(SocketClaim.mayTake(answers: { asked += 1; return true }, pause: { pauses += 1 }))
        XCTAssertEqual(asked, 5)
        XCTAssertEqual(pauses, 4)
    }

    func testASocketNobodyAnswersOnIsTaken() {
        XCTAssertTrue(SocketClaim.mayTake(answers: { false }, pause: { XCTFail("no need to wait") }))
    }

    // A restart's old copy still answering for a moment as it quits.
    func testAnOldCopyOnItsWayOutGetsAMoment() {
        var answers = [true, true, false]
        XCTAssertTrue(SocketClaim.mayTake(answers: { answers.removeFirst() }, pause: {}))
    }
}
