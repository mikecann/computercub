import Foundation

// Where each window's "Over to you" handoff stands: the panel up for Mike, and the Dones
// he's clicked that the agent who asked hasn't heard yet. Until 4 Dec 2026 a finished one
// was simply forgotten, so an agent that ran the handoff again after Mike clicked Done (as
// the reply tells it to, to wait) put a fresh panel and sound in front of him and waited
// for a second Done he didn't expect. A Done is kept for the agent session that asked, so
// another agent asking the same thing gets its own panel, and a newer request in the
// window doesn't wipe it.
public struct HandoffLedger<Window: Hashable, Session: Equatable> {
    public enum Step: Equatable {
        case show  // a new panel
        case alreadyUp  // one's waiting for him; bring it forward
        case alreadyDone  // he's done this very one and its agent hasn't heard yet
        case busy(String)  // another task's panel is up there; this one waits its turn
    }

    // A Done nobody heard about only counts for a re-run this soon after it.
    public static var keepsDone: TimeInterval { 600 }

    private struct Request {
        let id: Int
        let message: String
        let session: Session
    }
    private struct Done {
        let window: Window
        let request: Request
        let at: Date
        var heard = false
    }
    private var up: [Window: Request] = [:]
    private var dones: [Done] = []
    private var nextID = 1

    public init() {}

    // An agent session asks Mike to do `message` in a window. The id is what to wait on.
    public mutating func ask(_ w: Window, session: Session, message: String, now: Date) -> (step: Step, id: Int) {
        if let id = claim(session: session, message: message, now: now, in: w) { return (.alreadyDone, id) }
        if let r = up[w] {
            // One panel a window: a different task waiting on his Done for this one would
            // report done for something he never saw.
            return r.message == message ? (.alreadyUp, r.id) : (.busy(r.message), r.id)
        }
        defer { nextID += 1 }
        up[w] = Request(id: nextID, message: message, session: session)
        return (.show, nextID)
    }

    // The latest Done of this session's `message` (in window `w`, or any window, as for
    // one that's since closed) that it hasn't heard, now heard. nil when there's none.
    public mutating func claim(session: Session, message: String, now: Date, in w: Window? = nil) -> Int? {
        guard let i = dones.indices.last(where: { i in
            let d = dones[i], ago = now.timeIntervalSince(d.at)
            return !d.heard && d.request.session == session && d.request.message == message
                && (w == nil || d.window == w) && ago >= 0 && ago < Self.keepsDone
        }) else { return nil }
        dones[i].heard = true
        return dones[i].request.id
    }

    // Mike clicked Done on request `id`'s panel. A panel left over from an older request
    // can't finish a newer one.
    public mutating func done(_ w: Window, id: Int, now: Date) {
        guard let r = up[w], r.id == id else { return }
        up[w] = nil
        dones.removeAll { now.timeIntervalSince($0.at) >= Self.keepsDone }
        dones.append(Done(window: w, request: r, at: now))
    }

    // Whether request `id` is still waiting for him, so its panel should be up.
    public func pending(_ w: Window, id: Int) -> Bool { up[w]?.id == id }

    // For an agent waiting on request `id`: true once he's done it, and then it's been
    // heard. Only a Done takes a panel down, so a request no longer up was done.
    public mutating func finished(_ w: Window, id: Int) -> Bool {
        guard up[w]?.id != id else { return false }
        for i in dones.indices where dones[i].request.id == id { dones[i].heard = true }
        return true
    }
}
