// What changed in a window between two looks, and which look a diff is against.
public enum SnapDiff {
    // The cheaper of a diff against the last look and the full list, as in BrowserBear.
    // Lines are counted, not just collected: until 4 Dec 2026 they went into sets, so a
    // second identical line (another "[menu]", a repeated text) never showed, and a list
    // sorted another way read as "(no change)".
    public static func diff(_ before: [String]?, _ after: [String]) -> (full: Bool, text: String) {
        let whole = after.joined(separator: "\n")
        guard let before else { return (true, whole) }
        if before == after { return (false, "(no change)") }
        let added = extra(after, over: before), removed = extra(before, over: after)
        // Same lines, new order (a list sorted by date): only the full list says so.
        if added.isEmpty && removed.isEmpty { return (true, whole) }
        let text = (removed.map { "- \($0)" } + added.map { "+ \($0)" }).joined(separator: "\n")
        // A navigation changes nearly everything; then the plain list is shorter.
        if text.count >= whole.count { return (true, whole) }
        return (false, "\(text)\n(\(after.count - added.count) unchanged)")
    }

    // The lines of `xs` that `ys` doesn't have as many of, in order; the later copies.
    static func extra(_ xs: [String], over ys: [String]) -> [String] {
        var left: [String: Int] = [:]
        for y in ys { left[y, default: 0] += 1 }
        return xs.filter { x in
            guard let n = left[x], n > 0 else { return true }
            left[x] = n - 1
            return false
        }
    }
}

// Each window's last look, which the next one is a diff against. A look only counts for
// the agent session that saw it, taken the same way: until 4 Dec 2026 there was one per
// window, so a second agent's first snap came back "(no change)" with none of the refs,
// and a click after `snap --all` listed every row past the first 40 as removed.
public struct LastLooks<Window: Hashable, Session: Equatable> {
    private struct Look { let lines: [String]; let session: Session?; let all: Bool }
    private var looks: [Window: Look] = [:]

    public init() {}

    public func lines(_ window: Window, session: Session?, all: Bool = false) -> [String]? {
        guard let l = looks[window], l.session == session, l.all == all else { return nil }
        return l.lines
    }

    public mutating func saw(_ lines: [String], in window: Window, session: Session?, all: Bool = false) {
        looks[window] = Look(lines: lines, session: session, all: all)
    }

}
