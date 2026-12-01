import XCTest
@testable import ComputerCubCore

final class SetupTests: XCTestCase {
    func testCompleteNeedsBoth() {
        XCTAssertTrue(SetupState(accessibility: .granted, screenRecording: .granted).isComplete)
        XCTAssertFalse(SetupState(accessibility: .granted, screenRecording: .missing).isComplete)
        XCTAssertFalse(SetupState(accessibility: .missing, screenRecording: .granted).isComplete)
    }

    func testReadyOnceAccessibilityIsOn() {
        XCTAssertTrue(SetupState(accessibility: .granted, screenRecording: .missing).isReady)
        XCTAssertFalse(SetupState(accessibility: .missing, screenRecording: .granted).isReady)
    }

    func testOpensAtLaunchWhenAnythingIsMissing() {
        XCTAssertTrue(SetupState(accessibility: .missing, screenRecording: .granted).opensAtLaunch(skippedScreenRecording: false))
        XCTAssertTrue(SetupState(accessibility: .granted, screenRecording: .missing).opensAtLaunch(skippedScreenRecording: false))
        XCTAssertFalse(SetupState(accessibility: .granted, screenRecording: .granted).opensAtLaunch(skippedScreenRecording: false))
    }

    func testLaterOnScreenRecordingStopsTheNagging() {
        // Screenshots are optional, so once Mike says Later it stays closed for that alone.
        XCTAssertFalse(SetupState(accessibility: .granted, screenRecording: .missing).opensAtLaunch(skippedScreenRecording: true))
        // But Accessibility is needed for everything, so it still opens for that.
        XCTAssertTrue(SetupState(accessibility: .missing, screenRecording: .missing).opensAtLaunch(skippedScreenRecording: true))
    }

    func testHeadlines() {
        XCTAssertEqual(SetupState(accessibility: .granted, screenRecording: .granted).headline, "ComputerCub is all set")
        XCTAssertEqual(SetupState(accessibility: .granted, screenRecording: .missing).headline, "ComputerCub is ready")
        XCTAssertEqual(SetupState(accessibility: .missing, screenRecording: .missing).headline, "Let ComputerCub use your Mac")
    }

    // The old code asked for a restart on every shot while Screen Recording was off, which
    // fails the second assertion here.
    func testScreenRecordingRestartsAtMostOncePerWindow() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(ScreenGrant.shouldRestart(lastAsked: nil, now: now, window: 300))
        XCTAssertFalse(ScreenGrant.shouldRestart(lastAsked: now.addingTimeInterval(-5), now: now, window: 300))
        XCTAssertTrue(ScreenGrant.shouldRestart(lastAsked: now.addingTimeInterval(-300), now: now, window: 300))
    }

    func testAnAskInTheFutureDoesntHoldRestartsOffForGood() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(ScreenGrant.shouldRestart(lastAsked: now.addingTimeInterval(3600), now: now, window: 300))
    }
}
