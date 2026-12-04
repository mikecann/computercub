import XCTest
@testable import ComputerCubCore

// What an agent meant to say, written out as argv and parsed back.
private enum Part {
    case word(String)
    case flag(String)
    case valued(String, String)
}

private let flagKeys = ["all", "full", "submit", "front", "pointer", "x"]
private let anyText = G.oneOf([
    G.string("ab-1 ", max: 4),
    G.element(["--", "--local", "--all", "--wait", "-", "-5", "", "--find", "e1", "w2", "--=", "---"]),
])
// A word before `--` is anything that doesn't start with "--", or --local, which is data there.
private let word = G.oneOf([G.string("ab-1 é", max: 4).map { $0.hasPrefix("--") ? "x" + $0 : $0 }, G.just("--local")])
private let part = G.oneOf([
    word.map(Part.word),
    G.element(flagKeys).map(Part.flag),
    zip(G.element(CommandArguments.valued.sorted()), anyText).map(Part.valued),
])

private func argv(_ parts: [Part]) -> [String] {
    parts.flatMap { p -> [String] in
        switch p {
        case .word(let w): [w]
        case .flag(let k): ["--" + k]
        case .valued(let k, let v): ["--" + k, v]
        }
    }
}

// The tester's own generator: G.int gives every value in its range (a zigzag that fell
// back for values off one side once made G.int(0...3) give 0, 1, 1, 3, never 2).
final class GeneratorProperties: XCTestCase {
    func testIntCoversItsRangeExactlyOnce() {
        for r in [0...3, -3...5, -5...0, -2...2, 4...9, -7...(-3), 0...0] {
            let size = r.upperBound - r.lowerBound + 1
            let got = (0..<size).map { v -> Int in var t = Tape(replay: [UInt64(v)]); return G.int(r).run(&t) }
            XCTAssertEqual(got.sorted(), Array(r), "\(r)")
            if r.contains(0) { XCTAssertEqual(got.first, 0, "\(r) shrinks to 0") }
        }
        // Ranges too wide for their size to fit in an Int still give values in them.
        for r in [Int.min...0, Int.min...Int.max, 0...Int.max] {
            forAll(G.int(r), count: 50) { r.contains($0) }
        }
    }
}

final class CommandArgumentProperties: XCTestCase {
    func testWrittenArgumentsParseBackToWhatWasMeant() {
        let gen = zip(G.array(part, max: 7), G.optional(G.array(anyText, max: 4)))
        forAll(gen) { parts, literal in
            let args = CommandArguments(argv(parts) + (literal.map { ["--"] + $0 } ?? []))
            var pos: [String] = [], flags: [String: String] = [:]
            for p in parts {
                switch p {
                case .word(let w): pos.append(w)
                case .flag(let k): flags[k] = ""
                case .valued(let k, let v): flags[k] = v
                }
            }
            pos += literal ?? []
            if args.pos != pos { return "pos \(args.pos) != \(pos)" }
            if args.flags != flags { return "flags \(args.flags) != \(flags)" }
            return nil
        }
    }

    // A valued flag with nothing after it is there but empty, so `has` sees it and its
    // number parses as nothing rather than eating a word that isn't there.
    func testATrailingValuedFlagIsPresentButEmpty() {
        forAll(zip(G.array(word, max: 4), G.element(CommandArguments.valued.sorted()))) { words, key in
            let a = CommandArguments(words + ["--" + key])
            return a.pos == words && a.flags == [key: ""]
        }
    }

    // Whatever the tokens, the parse is the one the rules give, worked out here a token at
    // a time from the end: before a `--`, a "--key" is a flag (taking the next token as its
    // value if it's a valued one), and anything else (--local included) is a word.
    func testAnyArgvParsesAsTheRulesSay() {
        forAll(G.array(anyText, max: 10)) { argv in
            var pos: [String] = [], flags: [String: String] = [:]
            var rest = argv[...], options = true
            while let s = rest.popFirst() {
                guard options, s.hasPrefix("--"), s != "--local" else { pos.append(s); continue }
                if s == "--" { options = false; continue }
                let key = String(s.dropFirst(2))
                flags[key] = CommandArguments.valued.contains(key) ? (rest.popFirst() ?? "") : ""
            }
            let a = CommandArguments(argv)
            if a.pos != pos { return "pos \(a.pos) != \(pos)" }
            return a.flags == flags ? nil : "flags \(a.flags) != \(flags)"
        }
        XCTAssertEqual(CommandArguments(["--all", "w1"]).pos, ["w1"])
    }

    // Only a leading --local picks local execution, and it takes nothing else with it.
    func testOnlyALeadingLocalIsAClientOption() {
        forAll(G.array(anyText, max: 6)) { argv in
            let c = ClientArguments(argv)
            if c.isLocal != (argv.first == "--local") { return "isLocal wrong" }
            return c.command == (c.isLocal ? Array(argv.dropFirst()) : argv) ? nil : "command changed"
        }
    }
}

final class ClientSessionProperties: XCTestCase {
    private struct Trace { var calls: [(args: [String], app: URL?)] = []; var local: [[String]] = []; var restarts = 0 }

    // Every routing case (private or not, with or without an app, any replies, a restart
    // that works or doesn't) against what should happen, reply for reply. Each reply says
    // which one it is, so handing back the wrong one shows.
    func testRoutingNeverBreaksThePrivateOrRestartRules() {
        let reply = G.optional(zip(G.bool, G.bool))
        // Half the time a reply asking for a restart, then anything, so a restart that works
        // and what comes after it get tried often, not once in a few hundred.
        let replies = G.oneOf([G.array(reply, max: 3), G.optional(zip(G.bool, G.bool)).map { [(false, true), $0] }])
        let argv = G.oneOf([G.array(anyText, max: 4), G.just(["shot", "w3"])])
        let gen = zip(zip(argv, G.bool), G.bool, G.bool, replies)
        let app = URL(fileURLWithPath: "/fixtures/ComputerCub.app")
        forAll(gen) { first, isPrivate, hasApp, flags in
            let (argv, restarted) = first
            let replies = flags.enumerated().map { i, f in f.map { ClientReply(ok: $0.0, out: "reply \(i)", restart: $0.1) } }
            var t = Trace(), queue = replies
            let out = ClientSession.run(
                ClientArguments(argv), isPrivate: isPrivate, app: hasApp ? app : nil,
                call: { a, u in t.calls.append((a, u)); return queue.isEmpty ? nil : queue.removeFirst() },
                local: { t.local.append($0); return ClientReply(ok: true, out: "local") },
                restart: { _ in t.restarts += 1; return restarted })
            let command = ClientArguments(argv).command
            // What should happen: the reply, how many calls, whether it restarted.
            let firstReply = replies.first ?? nil
            let expect: (out: ClientReply?, calls: Int, restarts: Int, local: Bool)
            if argv.first == "--local" || (!isPrivate && !hasApp) {
                expect = (ClientReply(ok: true, out: "local"), 0, 0, true)
            } else if isPrivate || firstReply == nil || firstReply!.ok || !firstReply!.restart {
                // Private never launches or restarts; a reply that worked, or doesn't ask, stands.
                expect = (firstReply, 1, 0, false)
            } else if !restarted {
                expect = (firstReply, 1, 1, false)
            } else {
                expect = (replies.count > 1 ? replies[1] : nil, 2, 1, false)
            }
            if out?.out != expect.out?.out || out?.ok != expect.out?.ok || out?.restart != expect.out?.restart { return "got \(String(describing: out)), expected \(String(describing: expect.out))" }
            if t.calls.count != expect.calls || t.restarts != expect.restarts { return "\(t.calls.count) calls and \(t.restarts) restarts" }
            if (t.local == [command]) != expect.local || t.local.count > 1 { return "local \(t.local)" }
            if !t.calls.allSatisfy({ $0.args == command }) { return "sent other args" }
            if isPrivate && t.calls.contains(where: { $0.app != nil }) { return "private could launch" }
            return nil
        }
    }

    // A restart that worked: the retry's reply is what comes back, whatever it says, and
    // no reply to the retry is no reply.
    func testARetryAfterARestartIsTheAnswer() {
        let app = URL(fileURLWithPath: "/fixtures/ComputerCub.app")
        for second in [ClientReply(ok: true, out: "second"), ClientReply(ok: false, out: "second"), nil] {
            var queue: [ClientReply?] = [ClientReply(ok: false, out: "first", restart: true), second]
            let out = ClientSession.run(ClientArguments(["shot", "w3"]), isPrivate: false, app: app,
                                        call: { _, _ in queue.removeFirst() }, local: { _ in ClientReply(ok: true, out: "local") }, restart: { _ in true })
            XCTAssertEqual(out?.out, second?.out)
            XCTAssertEqual(out?.ok, second?.ok)
        }
    }
}
