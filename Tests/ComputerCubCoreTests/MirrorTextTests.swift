import XCTest
@testable import ComputerCubCore

final class MirrorTextTests: XCTestCase {
    private func lines(_ messages: [String]) -> String {
        messages.map { #"{"eventMessage":"\#($0)","category":"RTI"}"# }.joined(separator: "\n") + "\n" + #"{"count":3,"finished":1}"#
    }

    // Spotlight opened on a freshly launched mirror: a session begins and keys land.
    func testASessionThatBeganIsOpen() {
        let log = lines(["removeRemoteTextInputViewIfExists()", "RTI Step 1: sessionDidBegin", "removeRemoteTextInputViewIfExists()", "addRemoteTextInputView(_:)"])
        XCTAssertEqual(MirrorText.link(ndjson: log), .open)
    }

    // 22 Nov: the session from connecting ended, and none began for Spotlight.
    func testASessionThatEndedIsClosed() {
        let log = lines(["addRemoteTextInputView(_:)", "RTI step: <private>", "removeRemoteTextInputViewIfExists()", "Removing remoteTextInputView",
                         "Deactivating NSTextInputContext for RemoteTextInputView", "RemoteTextInputView deinit"])
        XCTAssertEqual(MirrorText.link(ndjson: log), .closed)
    }

    // Moving between fields: the old view's deinit lands after the new one is added.
    func testALateDeinitDoesNotCloseANewSession() {
        let log = lines(["Removing remoteTextInputView", "addRemoteTextInputView(_:)", "RemoteTextInputView deinit"])
        XCTAssertEqual(MirrorText.link(ndjson: log), .open)
    }

    func testNothingSaidIsUnknown() {
        XCTAssertEqual(MirrorText.link(ndjson: lines(["setIsRTIEnabled(_:) successfully set rti enabled state to true"])), .unknown)
        XCTAssertEqual(MirrorText.link(ndjson: ""), .unknown)
    }

    // Only changes from after the keys went count, not the last `type`'s.
    func testTypingShowsAsADocumentChangeAfterTheKeys() {
        let log = #"{"eventMessage":"RTI step: sessionDocumentDidChange","timestamp":"2026-11-22 07:50:47.845123+0800"}"#
        let before = MirrorText.clock.date(from: "2026-11-22 07:50:47.500000+0800")!
        XCTAssertTrue(MirrorText.changed(ndjson: log, after: before))
        XCTAssertFalse(MirrorText.changed(ndjson: log, after: before.addingTimeInterval(1)))
        XCTAssertFalse(MirrorText.changed(ndjson: lines(["removeRemoteTextInputViewIfExists()"]), after: .distantPast))
    }
}
