import CoreGraphics
import XCTest
@testable import ComputerCubCore

final class ElementNumberProperties: XCTestCase {
    // Runs one after another, each saving at the points Desktop does (when mint says so,
    // and whenever a new window ref is saved), and starting from the last thing saved:
    // no number is ever handed out twice, and every older one reads as stale.
    func testNoNumberIsReusedAcrossAnyRunOfRestarts() {
        // Each run: how many numbers it hands out, and after which ones a window ref saves.
        let run = zip(G.int(0...1200), G.array(G.int(0...1200), max: 3))
        let near = G.int(-3000...3000).map { Int.max / 2 + $0 }
        forAll(zip(G.optional(G.oneOf([G.int(-5...3000), near])), G.array(run, max: 5))) { firstSaved, runs in
            var saved = firstSaved
            var handed = Set<Int>()
            for (count, windowSaves) in runs {
                var n = ElementNumbers(saved: saved)
                // Past the cap a damaged file starts afresh, past nothing the last run gave out.
                if saved.map({ $0 > Int.max / 2 }) == true { handed.removeAll() }
                if handed.contains(where: { $0 >= n.first }) { return "a number from before reads as current" }
                for i in 0..<count {
                    if windowSaves.contains(i) { saved = n.reserved }
                    let (number, save) = n.mint()
                    if number < n.first || !handed.insert(number).inserted { return "reused e\(number)" }
                    if number >= n.reserved { return "e\(number) not covered by \(n.reserved)" }
                    if save { saved = n.reserved }
                }
                if windowSaves.contains(count) { saved = n.reserved }
            }
            return nil
        }
    }

    // Whatever a damaged refs file says, starting never traps and numbers still count up.
    func testAnySavedValueStartsSafely() {
        forAll(G.oneOf([G.anyInt, G.element([Int.max, Int.max - 1, Int.max - 500, Int.min, 0, -1])])) { saved in
            var n = ElementNumbers(saved: saved)
            let a = n.mint().number, b = n.mint().number
            return a >= 1 && b > a && n.reserved > b
        }
    }
}

final class ShotMapProperties: XCTestCase {
    private let map = zip(
        zip(G.double(-3000...3000), G.double(-3000...3000)),
        G.element([0.5, 1, 1.5, 2, 3] as [CGFloat]),
        zip(G.int(1...4000), G.int(1...4000)),
        zip(G.int(1...3000), G.int(1...3000))
    ).map { o, s, size, win in
        ShotMap(origin: CGPoint(x: o.0, y: o.1), scale: s, size: CGSize(width: size.0, height: size.1),
                windowSize: CGSize(width: win.0, height: win.1))
    }

    // A pixel and the point it maps to agree, and the picture's corners map to its frame.
    func testPixelsMapBackAndForth() {
        forAll(zip(map, G.double(-100...5000), G.double(-100...5000))) { m, x, y in
            let p = m.point(x: x, y: y)
            let back = ((p.x - m.origin.x) * m.scale.width, (p.y - m.origin.y) * m.scale.height)
            guard abs(back.0 - x) < 1e-6 * max(1, abs(x)), abs(back.1 - y) < 1e-6 * max(1, abs(y)) else { return "\(p) doesn't map back" }
            // Moving right or down in the picture moves right or down in the window.
            let q = m.point(x: x + 1, y: y + 1)
            return q.x > p.x && q.y > p.y ? nil : "not monotone"
        }
    }

    func testInPictureIsExactlyThePixelGrid() {
        forAll(zip(map, G.double(-10...4100), G.double(-10...4100))) { m, x, y in
            m.inPicture(x: x, y: y) == (x >= 0 && y >= 0 && x < Double(m.size.width) && y < Double(m.size.height))
        }
    }

    // A window the same size, give or take AX's fractions, is never stale; a real resize is.
    func testOnlyAResizePastAPointIsStale() {
        forAll(zip(map, G.double(-1...1), G.double(-1...1), G.double(-500...500))) { m, dw, dh, grow in
            let w = m.windowSize
            if m.stale(windowSize: CGSize(width: w.width + dw, height: w.height + dh)) { return "jitter read as a resize" }
            let resized = CGSize(width: w.width + grow, height: w.height)
            return m.stale(windowSize: resized) == (abs(grow) > 1) ? nil : "resize of \(grow) misread"
        }
    }
}

final class PictureChangeProperties: XCTestCase {
    private let picture = zip(G.int(1...24), G.int(1...16), G.int(0...255)).flatMap { w, h, base in
        G.array(zip(G.int(0...(w * h - 1)), G.int(0...255)), max: 40).map { edits in
            var a = [UInt8](repeating: UInt8(base), count: w * h)
            var b = a
            for (i, v) in edits { b[i] = UInt8(v) }
            if edits.isEmpty { a = b }
            return (w, a, b)
        }
    }
    private let part = G.optional(zip(G.double(-2...2), G.double(-2...2), G.double(-1...3), G.double(-1...3))
        .map { CGRect(x: $0, y: $1, width: $2, height: $3) })

    func testNothingChangedIsNeverAMoveAndOrderDoesNotMatter() {
        forAll(zip(picture, part)) { pic, part in
            let (w, a, b) = pic
            if PictureChange.moved(a, a, width: w, part: part) { return "a still picture moved" }
            return PictureChange.moved(a, b, width: w, part: part) == PictureChange.moved(b, a, width: w, part: part) ? nil : "not symmetric"
        }
    }

    // Any rect, even one off the picture, inverted, or not a number, gives an answer.
    func testAnyPartGivesAnAnswer() {
        let odd = G.element([CGFloat.nan, .infinity, -.infinity, 1e300, -1e300, 0, 0.5])
        // In small steps, because CI's compiler gave up on it as one expression.
        let inside = { (r: CGRect) -> Bool in r.minX >= 0 && r.minY >= 0 && r.maxX <= 1 && r.maxY <= 1 }
        forAll(zip(picture, odd, odd, odd)) { made -> Bool in
            let (pic, x, y, s) = made
            _ = PictureChange.moved(pic.1, pic.2, width: pic.0, part: CGRect(x: x, y: y, width: s, height: s))
            // And the parts made from odd AX frames are always inside the picture.
            let el = CGRect(x: x, y: y, width: s, height: s), win = CGRect(x: 0, y: 0, width: 800, height: 600)
            return inside(PictureChange.column(of: el, in: win)) && inside(PictureChange.band(of: el, in: win))
        }
    }

    // The watched column and band are always inside the picture, at least their minimum
    // size, and hold the element's middle when it's in the window.
    func testColumnAndBandStayInThePicture() {
        let rect = zip(G.double(-500...3000), G.double(-500...3000), G.double(0...3000), G.double(0...3000))
            .map { CGRect(x: $0, y: $1, width: $2, height: $3) }
        forAll(zip(rect, rect)) { el, win in
            for (r, minSize) in [(PictureChange.column(of: el, in: win), 0.125), (PictureChange.band(of: el, in: win), 0.25)] {
                if r.minX < 0 || r.minY < 0 || r.maxX > 1 + 1e-9 || r.maxY > 1 + 1e-9 { return "\(r) leaves the picture" }
                if min(r.width, r.height) < minSize - 1e-9 { return "\(r) too small" }
            }
            guard win.width > 0, win.height > 0, win.contains(CGPoint(x: el.midX, y: el.midY)) else { return nil }
            let c = PictureChange.column(of: el, in: win), mid = (el.midX - win.minX) / win.width
            return c.minX - 1e-9 <= mid && mid <= c.maxX + 1e-9 ? nil : "column misses the element"
        }
    }
}

final class PresenceProperties: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

    // With no borrow, it's just the idle clock.
    func testWithoutABorrowItIsTheClock() {
        forAll(G.double(0...100_000)) { idle in
            Presence().lastInput(idle: idle, now: self.now) == self.now.addingTimeInterval(-idle)
        }
    }

    // A borrow's own input never makes him look present: if he was away before it, and
    // the only input since is the borrow's, he's still away.
    func testABorrowAloneNeverMakesHimPresent() {
        // Up to 1.99 s: at exactly 2, Date's rounding (about 1e-10 s) can land either side.
        forAll(zip(G.double(121...100_000), G.double(0...3600), G.double(0...1.99))) { awayFor, sinceBorrow, lag in
            var p = Presence()
            let end = self.now.addingTimeInterval(-sinceBorrow)
            p.borrowEnded(at: end, humanBefore: end.addingTimeInterval(-awayFor))
            // The clock's last input is the borrow's own, up to 2 s after it ended.
            let idle = max(0, sinceBorrow - lag)
            return !p.active(idle: idle, now: self.now) || sinceBorrow + awayFor < 120
        }
    }

    // Input after the borrow is his.
    func testInputAfterABorrowIsHis() {
        forAll(zip(G.double(0...3600), G.double(0...119))) { sinceBorrow, idle in
            var p = Presence()
            let end = self.now.addingTimeInterval(-sinceBorrow)
            p.borrowEnded(at: end, humanBefore: nil)
            guard idle + 2 < sinceBorrow else { return true }
            return p.active(idle: idle, now: self.now)
        }
    }

    // A wider window never makes him less present.
    func testActiveGrowsWithTheWindow() {
        forAll(zip(G.double(0...1000), G.double(0...1000), G.double(0...1000))) { idle, a, b in
            let p = Presence()
            return !p.active(idle: idle, now: self.now, within: min(a, b)) || p.active(idle: idle, now: self.now, within: max(a, b))
        }
    }
}

final class LifecycleProperties: XCTestCase {
    // It takes the socket exactly when some try finds nothing answering, asks at most
    // `tries` times, and pauses only between tries.
    func testSocketClaimAsksAtMostTriesAndPausesBetween() {
        forAll(zip(G.int(-2...8), G.array(G.bool, max: 10))) { tries, answers in
            var asked = 0, paused = 0
            let took = SocketClaim.mayTake(tries: tries, answers: {
                defer { asked += 1 }
                return asked < answers.count ? answers[asked] : true
            }, pause: { paused += 1 })
            let limit = max(1, tries)
            let firstFree = (0..<limit).first { $0 < answers.count && !answers[$0] }
            if took != (firstFree != nil) { return "took \(took) with answers \(answers.prefix(limit))" }
            if asked != (firstFree.map { $0 + 1 } ?? limit) { return "asked \(asked) times" }
            if paused != asked - 1 { return "paused \(paused) for \(asked) asks" }
            return nil
        }
    }

    func testScreenGrantRestartsAtMostOncePerWindow() {
        let t0 = Date(timeIntervalSinceReferenceDate: 0)
        forAll(zip(G.optional(G.double(-1000...1000)), G.double(-1000...1000), G.double(1...600))) { last, now, window in
            let ok = ScreenGrant.shouldRestart(lastAsked: last.map { t0.addingTimeInterval($0) }, now: t0.addingTimeInterval(now), window: window)
            guard let last else { return ok }
            let ago = now - last
            return ok == (ago >= window || ago < 0)
        }
    }

    // The log's last word on the session is the answer, whatever else is in between.
    func testMirrorLinkIsTheLastSessionStep() {
        let line = G.element([
            "addRemoteTextInputView(_:)", "Removing remoteTextInputView", "removeRemoteTextInputViewIfExists()",
            "deinit", "sessionDocumentDidChange", "", "{not json",
        ])
        forAll(G.array(line, max: 10)) { msgs in
            let ndjson = msgs.map { $0 == "{not json" ? $0 : #"{"eventMessage":"\#($0)"}"# }.joined(separator: "\n")
            var expect = MirrorText.Link.unknown
            for m in msgs where m != "{not json" {
                if m.hasPrefix("addRemoteTextInputView") { expect = .open }
                if m.hasPrefix("Removing remoteTextInputView") { expect = .closed }
            }
            return MirrorText.link(ndjson: ndjson) == expect
        }
    }

    // The walk up from the app's focus finds the target within its bound, and ends on
    // any tree, loops included.
    func testKeyFocusFindsAnAncestorAndEndsOnLoops() {
        // parent[i] is i's parent index, or nil; nodes may loop.
        let tree = G.int(1...20).flatMap { n in G.array(G.optional(G.int(0...(n - 1))), max: n).map { (n, $0) } }
        forAll(zip(tree, G.int(0...19), G.optional(G.int(0...19)), G.bool)) { tree, target, focused, says in
            let (n, parents) = tree
            let parent = { (i: Int) -> Int? in i < parents.count ? parents[i] : nil }
            let target = target % n, focused = focused.map { $0 % n }
            let got = KeyFocus.holds(target: target, appFocused: focused, targetSaysFocused: says, parent: parent, same: ==)
            guard var at = focused else { return got == says }
            var path = [at]
            while path.count < 12, let up = parent(at) { at = up; path.append(at) }
            return got == path.contains(target)
        }
    }
}

final class HandoffLedgerProperties: XCTestCase {
    private typealias Ledger = HandoffLedger<Int, Int>
    private enum Op { case ask(Int, Int, Int, String), done(Int, Int), heard(Int, Int, Int), claim(Int, String), later(Double) }
    private static let targets = ["w1", "Chrome"]

    // Any run of asks (two agent sessions, two tasks, two windows, each named either of two
    // ways), Dones (from current panels or stale ones), the replies saying so going
    // out, claims, and time passing, against a model: a panel waiting for him is never
    // doubled and a different task waits its turn; a claim finds exactly the requests its
    // session asked for under that name, that he's done in the last 10 minutes, and it
    // hasn't been told about; telling one session doesn't tell another.
    func testEachDoneIsHeardByWhoAskedOnly() {
        let message = G.element(["sign in", "pick an account"])
        let op = G.oneOf([
            zip(zip(G.int(0...1), G.int(0...1)), G.int(0...1), message).map { Op.ask($0.0, $0.1, $1, $2) }, zip(G.int(0...1), G.int(0...20)).map(Op.done),
            zip(G.int(0...20), G.int(0...1), G.int(0...1)).map(Op.heard), zip(G.int(0...1), message).map(Op.claim),
            G.element([1.0, 300, 599, 601, 3600]).map(Op.later),
        ])
        forAll(G.array(op, max: 24)) { ops in
            var ledger = Ledger()
            var now = Date(timeIntervalSinceReferenceDate: 0)
            struct Asker: Equatable { let session: Int; let target: String }
            struct Request { let w: Int; let id: Int; let message: String; var askers: [Asker] }
            struct Done { let r: Request; let at: Date; var unheard: [Asker] }
            var up: [Int: Request] = [:]
            var dones: [Done] = []
            var issued: [Int] = []
            for o in ops {
                switch o {
                case .later(let s): now += s
                case .done(let w, let k):
                    let id = issued.isEmpty ? 0 : issued[k % issued.count]
                    if ledger.pending(w, id: id) != (up[w]?.id == id) { return "pending wrong" }
                    ledger.done(w, id: id, now: now)
                    if let r = up[w], r.id == id { up[w] = nil; dones.append(Done(r: r, at: now, unheard: r.askers)) }
                case .heard(let k, let session, let name):
                    guard !issued.isEmpty else { continue }
                    let id = issued[k % issued.count], t = Self.targets[name]
                    ledger.heard(id, session: session, target: t)
                    for i in dones.indices where dones[i].r.id == id { dones[i].unheard.removeAll { $0 == Asker(session: session, target: t) } }
                case .claim(let session, let message):
                    for t in Self.targets {
                        let expect = dones.last { $0.r.message == message && $0.unheard.contains(Asker(session: session, target: t)) && now.timeIntervalSince($0.at) < 600 }
                        let got = ledger.claim(session: session, target: t, message: message, now: now)
                        if got?.id != expect?.r.id || got?.window != expect?.r.w { return "claim by \(session) for \(t) gave \(String(describing: got))" }
                    }
                case .ask(let w, let session, let name, let message):
                    let asker = Asker(session: session, target: Self.targets[name])
                    let (step, id) = ledger.ask(w, session: session, target: asker.target, message: message, now: now)
                    let expect: Ledger.Step
                    if let i = dones.indices.last(where: { dones[$0].r.message == message && dones[$0].unheard.contains(asker) && now.timeIntervalSince(dones[$0].at) < 600 }),
                       dones[i].r.w == w {
                        expect = .alreadyDone
                        if id != dones[i].r.id { return "done, but another request" }
                    } else if var r = up[w] {
                        expect = r.message == message ? .alreadyUp : .busy(r.message)
                        if id != r.id { return "pending, but another request" }
                        if expect == .alreadyUp, !r.askers.contains(asker) { r.askers.append(asker); up[w] = r }
                    } else {
                        expect = .show
                        if issued.contains(id) { return "request id \(id) reused" }
                        up[w] = Request(w: w, id: id, message: message, askers: [asker])
                        issued.append(id)
                    }
                    if step != expect { return "ask on \(w) gave \(step), expected \(expect)" }
                }
            }
            return nil
        }
    }

    // The bug: Done clicked while the agent wasn't waiting, then the same handoff again.
    // It's done until the reply saying so has gone; another task still gets its own panel.
    func testARerunAfterDoneIsDoneWithoutASecondPanel() {
        var l = Ledger()
        let t = Date(timeIntervalSinceReferenceDate: 0)
        let signIn = l.ask(3, session: 1, target: "w3", message: "sign in", now: t)
        XCTAssertEqual(signIn.step, .show)
        l.done(3, id: signIn.id, now: t + 310)
        XCTAssertEqual(l.claim(session: 1, target: "w3", message: "sign in", now: t + 311)?.id, signIn.id)
        // The reply never got there, so the next run still hears it.
        XCTAssertEqual(l.claim(session: 1, target: "w3", message: "sign in", now: t + 312)?.id, signIn.id)
        l.heard(signIn.id, session: 1, target: "w3")
        XCTAssertNil(l.claim(session: 1, target: "w3", message: "sign in", now: t + 313))
        let pick = l.ask(3, session: 1, target: "w3", message: "pick an account", now: t)
        XCTAssertEqual(pick.step, .show)
        // The sign-in panel's Done, from a panel left over, finishes nothing now.
        l.done(3, id: signIn.id, now: t + 315.5)
        XCTAssertTrue(l.pending(3, id: pick.id))
    }

    // One session asking about one window under two names hears each separately; and a
    // Done between a retry's claim and its ask is still done, not a second panel.
    func testEachNameIsHeardOnItsOwnAndALateDoneCounts() {
        var l = Ledger()
        let t = Date(timeIntervalSinceReferenceDate: 0)
        let a = l.ask(3, session: 1, target: "Chrome", message: "sign in", now: t).id
        XCTAssertEqual(l.ask(3, session: 1, target: "w3", message: "sign in", now: t).step, .alreadyUp)
        XCTAssertNil(l.claim(session: 1, target: "w3", message: "sign in", now: t + 1))
        l.done(3, id: a, now: t + 2)
        XCTAssertEqual(l.ask(3, session: 1, target: "w3", message: "sign in", now: t + 3).step, .alreadyDone)
        l.heard(a, session: 1, target: "w3")
        XCTAssertNil(l.claim(session: 1, target: "w3", message: "sign in", now: t + 4))
        XCTAssertEqual(l.claim(session: 1, target: "Chrome", message: "sign in", now: t + 4)?.id, a)
    }

    // The review panel's cases (4 Dec 2026). A's wait ran out and Mike clicked Done. B
    // asking the same thing gets its own panel, not A's Done; C asking something else
    // doesn't wipe it; A naming another window doesn't get it. B joining A's panel and
    // hearing it doesn't tell A.
    func testADoneIsKeptForWhoAsked() {
        var l = Ledger()
        let t = Date(timeIntervalSinceReferenceDate: 0)
        let a = l.ask(3, session: 1, target: "Chrome", message: "sign in", now: t).id
        XCTAssertEqual(l.ask(3, session: 2, target: "w3", message: "sign in", now: t).step, .alreadyUp)
        l.done(3, id: a, now: t + 90)
        l.heard(a, session: 2, target: "w3")
        XCTAssertNil(l.claim(session: 2, target: "w3", message: "sign in", now: t + 91))
        XCTAssertEqual(l.ask(3, session: 3, target: "w3", message: "pick an account", now: t).step, .show)
        XCTAssertNil(l.claim(session: 1, target: "w99", message: "sign in", now: t + 92))
        XCTAssertEqual(l.claim(session: 1, target: "Chrome", message: "sign in", now: t + 93)?.window, 3)
        XCTAssertNil(l.claim(session: 1, target: "Chrome", message: "sign in", now: t + 90 + 600))
    }
}

final class WheelProperties: XCTestCase {
    // Bursts add up to the scroll (Wheel.lines keeps it to 300), all one way, none empty or bigger than a wheel's.
    func testBurstsAddUpAndStaySmall() {
        forAll(G.oneOf([G.int(-200...200), G.int(-10_000...10_000)]).map(Int32.init)) { lines in
            let b = Wheel.bursts(lines)
            if b.reduce(0, { $0 + Int64($1) }) != Int64(lines) { return "sums to the wrong amount" }
            if b.contains(where: { $0 == 0 || abs(Int64($0)) > 5 || ($0 > 0) != (lines > 0) }) { return "a burst is empty, big or the wrong way" }
            return b.count == Int((abs(Int64(lines)) + 4) / 5) ? nil : "\(b.count) bursts"
        }
    }

    func testLinesNeverTrapAndPointTheRightWay() {
        let h = G.oneOf([G.double(0...5000), G.element([CGFloat.nan, .infinity, -.infinity, 1e300, -50])])
        forAll(zip(h, G.bool)) { points, up in
            let n = Wheel.lines(points, perLine: 9, up: up)
            let size = points.isFinite ? Int32(min(max((points / 9).rounded(), 0), 300)) : 0
            return n == (up ? size : -size)
        }
    }
}
