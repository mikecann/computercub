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
    zip(G.element(Array(CommandArguments.valued).sorted()), anyText).map(Part.valued),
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
        forAll(zip(G.array(word, max: 4), G.element(Array(CommandArguments.valued)))) { words, key in
            let a = CommandArguments(words + ["--" + key])
            return a.pos == words && a.flags == [key: ""]
        }
    }

    // Whatever the tokens, parsing loses nothing and invents nothing: words keep their
    // order, --local is never an option, no key is empty, and every token is accounted for.
    func testAnyArgvIsFullyAccountedFor() {
        forAll(G.array(anyText, max: 10)) { argv in
            let a = CommandArguments(argv)
            if a.flags.keys.contains("local") { return "--local became a flag" }
            if a.flags.keys.contains("") { return "empty flag key" }
            var rest = a.pos[...]
            for s in argv where s == rest.first { rest = rest.dropFirst() }
            if !rest.isEmpty { return "pos \(a.pos) isn't in argv order" }
            if !argv.contains(where: { $0.hasPrefix("--") && $0 != "--local" }) {
                return a.pos == argv && a.flags.isEmpty ? nil : "plain words changed"
            }
            return nil
        }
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

    // Every routing case: private or not, with or without an app, any reply sequence.
    func testRoutingNeverBreaksThePrivateOrRestartRules() {
        let reply = G.optional(zip(G.bool, G.bool).map { ClientReply(ok: $0, out: "r", restart: $1) })
        let gen = zip(zip(G.array(anyText, max: 4), G.bool), G.bool, G.bool, G.array(reply, max: 3))
        let app = URL(fileURLWithPath: "/fixtures/ComputerCub.app")
        forAll(gen) { first, isPrivate, hasApp, replies in
            let (argv, restarted) = first
            var t = Trace(), queue = replies
            let out = ClientSession.run(
                ClientArguments(argv), isPrivate: isPrivate, app: hasApp ? app : nil,
                call: { a, u in t.calls.append((a, u)); return queue.isEmpty ? nil : queue.removeFirst() },
                local: { t.local.append($0); return ClientReply(ok: true, out: "local") },
                restart: { _ in t.restarts += 1; return restarted })
            let command = ClientArguments(argv).command
            if argv.first == "--local" {
                return t.local == [command] && t.calls.isEmpty && t.restarts == 0 ? nil : "--local didn't stay local"
            }
            if !t.calls.allSatisfy({ $0.args == command }) { return "sent other args" }
            if isPrivate {
                if !t.local.isEmpty { return "private fell back to local" }
                if t.restarts > 0 || t.calls.count != 1 || t.calls[0].app != nil { return "private could launch or restart" }
                return nil
            }
            if t.restarts > 1 || t.calls.count > 2 { return "restarted more than once" }
            if !hasApp { return t.local == [command] && t.calls.isEmpty ? nil : "unbundled didn't run locally" }
            if t.calls.count == 2 && (t.restarts != 1 || !restarted) { return "retried without a restart" }
            // A restart that didn't happen isn't replayed: the reply asking for it stands.
            if t.restarts == 1 && !restarted && (t.calls.count != 1 || out?.restart != true) { return "replayed after a failed restart" }
            // A reply is only ever the last one the service gave.
            if let out, t.calls.count == 2, let second = replies.dropFirst().first ?? nil, out.out != second.out { return "wrong reply" }
            if out == nil && (replies.first ?? nil) != nil && t.calls.count == 1 { return "lost the reply" }
            return nil
        }
    }
}
