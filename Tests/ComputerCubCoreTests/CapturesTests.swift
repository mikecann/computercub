import XCTest
@testable import ComputerCubCore

final class CapturesTests: XCTestCase {
    private var shots: URL!, reads: URL!

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cub-captures-\(UUID().uuidString)")
        shots = root.appendingPathComponent("shots")
        reads = root.appendingPathComponent("reads")
        for dir in [shots!, reads!] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    }

    private func capture(_ dir: URL, _ name: String, _ session: pid_t?) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        Captures.own(url, session: session)
        return url
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func testCleanLeavesAnotherSessionsCaptures() throws {
        let mine = [try capture(shots, "a.png", 41), try capture(reads, "a.txt", 41)]
        let theirs = try capture(shots, "b.png", 42), unmarked = try capture(shots, "c.png", nil)
        let result = Captures.clean([shots, reads], session: 41, all: false)
        XCTAssertEqual(result.deleted, 2)
        XCTAssertEqual(result.left, 2)
        XCTAssertFalse(mine.contains(where: exists))
        XCTAssertTrue(exists(theirs) && exists(unmarked))
    }

    func testCleanWithNoSessionTakesNothing() throws {
        let unmarked = try capture(shots, "a.png", nil)
        XCTAssertEqual(Captures.clean([shots, reads], session: nil, all: false).deleted, 0)
        XCTAssertTrue(exists(unmarked))
    }

    func testAllTakesEveryones() throws {
        _ = try capture(shots, "a.png", 41)
        _ = try capture(reads, "b.txt", nil)
        let result = Captures.clean([shots, reads], session: 42, all: true)
        XCTAssertEqual(result.deleted, 2)
        XCTAssertEqual(result.left, 0)
    }

    func testSweepGoesByAgeWhoeverTookIt() throws {
        let url = try capture(shots, "a.png", 41)
        Captures.sweep([shots, reads], olderThan: 3600)
        XCTAssertTrue(exists(url))
        Captures.sweep([shots, reads], olderThan: 3600, now: Date().addingTimeInterval(3700))
        XCTAssertFalse(exists(url))
    }
}
