import Foundation

// Screenshots and saved reads, each marked with the agent session that took it. On 23 Dec
// one thread's `clean` deleted the pictures another thread was still using, so it takes
// only its own. The mark is on the file, so it outlives a restart of the service.
public enum Captures {
    private static let mark = "app.mikecann.computercub.session"

    public static func own(_ url: URL, session: pid_t?) {
        guard let session else { return }
        let value = Array(String(session).utf8)
        setxattr(url.path, mark, value, value.count, 0, 0)
    }

    public static func owner(_ url: URL) -> pid_t? {
        var buffer = [UInt8](repeating: 0, count: 32)
        let count = getxattr(url.path, mark, &buffer, buffer.count, 0, 0)
        return count > 0 ? pid_t(String(decoding: buffer.prefix(count), as: UTF8.self)) : nil
    }

    // Deletes this session's captures, or everyone's. `left` is how many it kept: someone
    // else's, or with no mark to say whose.
    public static func clean(_ dirs: [URL], session: pid_t?, all: Bool) -> (deleted: Int, left: Int) {
        var deleted = 0, left = 0
        for url in dirs.flatMap(files) {
            let mine = session != nil && owner(url) == session
            if all || mine, (try? FileManager.default.removeItem(at: url)) != nil { deleted += 1 } else { left += 1 }
        }
        return (deleted, left)
    }

    public static func sweep(_ dirs: [URL], olderThan age: TimeInterval, now: Date = Date()) {
        for url in dirs.flatMap(files) {
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
            if now.timeIntervalSince(modified) >= age { try? FileManager.default.removeItem(at: url) }
        }
    }

    private static func files(_ dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).map { dir.appendingPathComponent($0) }
    }
}
