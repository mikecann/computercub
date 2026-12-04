import Foundation

// Where each window's "Over to you" handoff stands: the panel up for Mike, and the Dones
// he's clicked that the agents who asked haven't heard yet. Until 4 Dec 2026 a finished one
// was simply forgotten, so an agent that ran the handoff again after Mike clicked Done (as
// the reply tells it to, to wait) put a fresh panel and sound in front of him and waited
// for a second Done he didn't expect.
//
// A Done is kept for each agent session that asked for it, with the target it named, so
// the same command run again hears it, even once the window has gone; another agent, or
// the same one asking about another window, gets its own panel. It's heard only once the
// reply saying so has been sent (`heard`), so a caller that hangs up first still gets it.
public struct HandoffLedger<Window: Hashable, Session: Equatable> {
    public enum Step: Equatable {
        case show  // a new panel
        case alreadyUp  // the same thing's waiting for him; bring it forward and wait on it
        case alreadyDone  // he's done it and this asker hasn't been told; nothing to show
        case busy(String)  // another task's panel is up there; this one waits its turn
    }

    // A Done nobody heard about only counts for a re-run this soon after it.
    public static var keepsDone: TimeInterval { 600 }

    private struct Asker: Equatable {
        let session: Session
        let target: String
    }
    private struct Request {
        let id: Int
        let window: Window
        let message: String
        var askers: [Asker]
    }
    private struct Done {
        let request: Request
        let at: Date
        var unheard: [Asker]
    }
    private var up: [Window: Request] = [:]
    private var dones: [Done] = []
    private var nextID = 1

    public init() {}

    // An agent session asks Mike to do `message` in window `w`, named as `target`. The id is
    // what to wait on. One he's done and it hasn't heard counts, even if he clicked Done a
    // moment ago, between a `claim` that found nothing and this.
    public mutating func ask(_ w: Window, session: Session, target: String, message: String, now: Date) -> (step: Step, id: Int) {
        if let d = claim(session: session, target: target, message: message, now: now), d.window == w { return (.alreadyDone, d.id) }
        let asker = Asker(session: session, target: target)
        if var r = up[w] {
            // One panel a window: a different task waiting on his Done for this one would
            // report done for something he never saw.
            guard r.message == message else { return (.busy(r.message), r.id) }
            if !r.askers.contains(asker) { r.askers.append(asker) }
            up[w] = r
            return (.alreadyUp, r.id)
        }
        defer { nextID += 1 }
        up[w] = Request(id: nextID, window: w, message: message, askers: [asker])
        return (.show, nextID)
    }

    // The latest of this session's requests, named `target`, that he's done and it hasn't
    // heard: its id and window. nil when there's none.
    public func claim(session: Session, target: String, message: String, now: Date) -> (id: Int, window: Window)? {
        let asker = Asker(session: session, target: target)
        return dones.last { d in
            let ago = now.timeIntervalSince(d.at)
            return d.request.message == message && d.unheard.contains(asker) && ago >= 0 && ago < Self.keepsDone
        }.map { ($0.request.id, $0.request.window) }
    }

    // That session has been told request `id` is done.
    public mutating func heard(_ id: Int, session: Session, target: String) {
        let asker = Asker(session: session, target: target)
        for i in dones.indices where dones[i].request.id == id { dones[i].unheard.removeAll { $0 == asker } }
    }

    // Mike clicked Done on request `id`'s panel. A panel left over from an older request
    // can't finish a newer one.
    public mutating func done(_ w: Window, id: Int, now: Date) {
        guard let r = up[w], r.id == id else { return }
        up[w] = nil
        dones.removeAll { now.timeIntervalSince($0.at) >= Self.keepsDone || $0.unheard.isEmpty }
        dones.append(Done(request: r, at: now, unheard: r.askers))
    }

    // Whether request `id` is still waiting for him, so its panel should be up. Only a Done
    // takes a panel down, so once it isn't, he's done it.
    public func pending(_ w: Window, id: Int) -> Bool { up[w]?.id == id }
}
