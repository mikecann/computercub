import Foundation

// Where each window's "Over to you" handoff stands: asked, done, and whether an agent has
// heard it's done. Until 4 Dec 2026 a finished one was simply forgotten, so an agent that
// ran the handoff again after Mike clicked Done (as the reply tells it to, to wait) put a
// fresh panel and sound in front of him and waited for a second Done he didn't expect.
public struct HandoffLedger<Window: Hashable> {
    public enum Step: Equatable {
        case show  // a new panel
        case alreadyUp  // one's waiting for him; bring it forward
        case alreadyDone  // he's done it and no agent has heard yet
    }

    // A Done no agent heard about only counts for a re-run this soon after it.
    public static var keepsDone: TimeInterval { 600 }

    private struct Entry {
        var doneAt: Date?
        var heard = false
    }
    private var entries: [Window: Entry] = [:]

    public init() {}

    public mutating func ask(_ w: Window, now: Date) -> Step {
        if let e = entries[w] {
            guard let at = e.doneAt else { return .alreadyUp }
            let ago = now.timeIntervalSince(at)
            if !e.heard, ago >= 0, ago < Self.keepsDone {
                entries[w]?.heard = true
                return .alreadyDone
            }
        }
        entries[w] = Entry()
        return .show
    }

    // Mike clicked Done.
    public mutating func done(_ w: Window, now: Date) {
        guard entries[w] != nil, entries[w]?.doneAt == nil else { return }
        entries[w]?.doneAt = now
    }

    // For an agent waiting: true once he's done (or there's nothing to wait for), and
    // then it's been heard.
    public mutating func finished(_ w: Window) -> Bool {
        guard let e = entries[w] else { return true }
        guard e.doneAt != nil else { return false }
        entries[w]?.heard = true
        return true
    }
}
