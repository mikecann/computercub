import Foundation

// Where each window's "Over to you" handoff stands: asked, done, and whether an agent has
// heard it's done. Until 4 Dec 2026 a finished one was simply forgotten, so an agent that
// ran the handoff again after Mike clicked Done (as the reply tells it to, to wait) put a
// fresh panel and sound in front of him and waited for a second Done he didn't expect.
public struct HandoffLedger<Window: Hashable> {
    public enum Step: Equatable {
        case show  // a new panel
        case alreadyUp  // one's waiting for him; bring it forward
        case alreadyDone  // he's done this very one and no agent has heard yet
        case busy(String)  // another task's panel is up there; this one waits its turn
    }

    // A Done no agent heard about only counts for a re-run this soon after it.
    public static var keepsDone: TimeInterval { 600 }

    private struct Entry {
        let id: Int
        let message: String
        var doneAt: Date?
        var heard = false
    }
    private var entries: [Window: Entry] = [:]
    private var nextID = 1

    public init() {}

    // An agent asks Mike to do `message` in a window. The id is what to wait on.
    public mutating func ask(_ w: Window, message: String, now: Date) -> (step: Step, id: Int) {
        if let e = entries[w] {
            // One panel a window: a different task waiting on his Done for this one would
            // report done for something he never saw.
            guard let at = e.doneAt else { return e.message == message ? (.alreadyUp, e.id) : (.busy(e.message), e.id) }
            let ago = now.timeIntervalSince(at)
            // Only the same request: another task in that window still needs its own panel.
            if !e.heard, e.message == message, ago >= 0, ago < Self.keepsDone {
                entries[w]?.heard = true
                return (.alreadyDone, e.id)
            }
        }
        defer { nextID += 1 }
        entries[w] = Entry(id: nextID, message: message)
        return (.show, nextID)
    }

    // Mike clicked Done on request `id`'s panel. A panel left over from an older request
    // can't finish a newer one.
    public mutating func done(_ w: Window, id: Int, now: Date) {
        guard entries[w]?.id == id, entries[w]?.doneAt == nil else { return }
        entries[w]?.doneAt = now
    }

    // Whether request `id` is still waiting for him, so its panel should be up.
    public func pending(_ w: Window, id: Int) -> Bool {
        entries[w].map { $0.id == id && $0.doneAt == nil } ?? false
    }

    // For an agent waiting on request `id`: true once he's done it, and then it's been
    // heard. A request that a newer one has replaced was done (only a Done lets a new
    // panel in), so a waiter that missed that Done by a poll still hears it.
    public mutating func finished(_ w: Window, id: Int) -> Bool {
        guard let e = entries[w], e.id == id else { return true }
        guard e.doneAt != nil else { return false }
        entries[w]?.heard = true
        return true
    }
}
