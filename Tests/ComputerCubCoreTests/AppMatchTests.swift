import XCTest
@testable import ComputerCubCore

final class AppMatchTests: XCTestCase {
    let apps = [
        AppCandidate(name: "Google Chrome", bundleID: "com.google.Chrome", executable: "Google Chrome", inDock: true),
        AppCandidate(name: "Google Chrome for Testing", bundleID: "com.google.chrome.for.testing", executable: "Google Chrome for Testing", inDock: true),
        AppCandidate(name: "Finder", bundleID: "com.apple.finder", executable: "Finder", inDock: true),
        // Chrome's alert helper runs as a menu bar app under the very same name.
        AppCandidate(name: "Google Chrome", bundleID: "com.google.Chrome.framework.AlertNotificationService", executable: "Google Chrome Helper (Alerts)", inDock: false),
        AppCandidate(name: "Mikey Mouse", bundleID: "com.mikerosoft.mikey-mouse", executable: "mikey-mouse", inDock: false),
        AppCandidate(name: "Snap It", bundleID: "com.mikerosoft.snap-it", executable: "SnapIt", inDock: false),
    ]

    func testDockAppsStillWin() {
        XCTAssertEqual(AppMatch.pick("Google Chrome", in: apps), .one(0))
        XCTAssertEqual(AppMatch.pick("chrome", in: apps), .one(0))
        XCTAssertEqual(AppMatch.pick("finder", in: apps), .one(2))
    }

    func testMenuBarAppsByNameBundleOrProgram() {
        XCTAssertEqual(AppMatch.pick("Mikey Mouse", in: apps), .one(4))
        XCTAssertEqual(AppMatch.pick("mikey-mouse", in: apps), .one(4))
        XCTAssertEqual(AppMatch.pick("com.mikerosoft.mikey-mouse", in: apps), .one(4))
        XCTAssertEqual(AppMatch.pick("mouse", in: apps), .one(4))
        XCTAssertEqual(AppMatch.pick("snapit", in: apps), .one(5))
    }

    func testAnExactMenuBarNameBeatsAPartialDockOne() {
        let list = [
            AppCandidate(name: "Snap It Editor", bundleID: nil, executable: nil, inDock: true),
            AppCandidate(name: "Snap It", bundleID: nil, executable: "SnapIt", inDock: false),
        ]
        XCTAssertEqual(AppMatch.pick("snap it", in: list), .one(1))
        XCTAssertEqual(AppMatch.pick("snap", in: list), .one(0))
    }

    func testNothingOrSeveral() {
        XCTAssertEqual(AppMatch.pick("zed", in: apps), .none)
        let two = [
            AppCandidate(name: "Index Ring", bundleID: nil, executable: nil, inDock: false),
            AppCandidate(name: "Index Tasks", bundleID: nil, executable: nil, inDock: false),
        ]
        XCTAssertEqual(AppMatch.pick("index", in: two), .several([0, 1]))
    }
}
