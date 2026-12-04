import CoreGraphics
import XCTest
@testable import ComputerCubCore

final class AppMatchProperties: XCTestCase {
    private let app = zip(
        G.oneOf([G.string("abcAB ", max: 6), G.element(["Google Chrome", "Chrome", "Google Chrome for Testing", "Notes", "Mikey Mouse", ""])]),
        G.optional(G.string("com.ab", max: 8)),
        G.optional(G.string("ab-c", max: 5)),
        G.bool
    ).map { AppCandidate(name: $0, bundleID: $1, executable: $2, inDock: $3) }
    private let query = G.oneOf([G.string("abcAB .-", max: 4), G.element(["chrome", "CHROME", "google", "com.", "mikey-mouse", "notes"])])

    // Spelled out with ranges so it can't lean on whichever `contains` is in scope.
    private func matches(_ q: String, _ a: AppCandidate) -> Bool {
        let q = q.lowercased()
        if q.isEmpty { return false }
        func has(_ s: String?) -> Bool { s.map { $0.lowercased().range(of: q) != nil } ?? false }
        return has(a.name) || has(a.bundleID) || (!a.inDock && has(a.executable))
    }

    private func exact(_ q: String, _ a: AppCandidate) -> Bool {
        let q = q.lowercased()
        return !q.isEmpty && (a.name.lowercased() == q || a.bundleID?.lowercased() == q || (!a.inDock && a.executable?.lowercased() == q))
    }

    // Whatever it picks matches the query, and it says "none" only when nothing does.
    func testItPicksOnlyWhatMatchesAndMissesNothing() {
        forAll(zip(query, G.array(app, max: 6))) { q, apps in
            switch AppMatch.pick(q, in: apps) {
            case .one(let i): return matches(q, apps[i]) ? nil : "\(apps[i].name) doesn't match"
            case .several(let hits):
                if hits.count < 2 { return "several with \(hits.count)" }
                // Exactly the matches in the Dock, or in the menu bar when nothing in the Dock matches.
                let dock = apps.indices.filter { apps[$0].inDock && matches(q, apps[$0]) }
                let tier = dock.isEmpty ? apps.indices.filter { !apps[$0].inDock && matches(q, apps[$0]) } : dock
                return hits == tier ? nil : "hits \(hits), expected \(tier)"
            case .none: return apps.contains { matches(q, $0) } ? "missed a match" : nil
            }
        }
    }

    // The review's cases: two Dock matches beat partial menu bar ones, but an exact name
    // anywhere beats a partial one, as the exact names are looked at first.
    func testSeveralInTheDockAndAnExactName() {
        func app(_ name: String, dock: Bool) -> AppCandidate { AppCandidate(name: name, bundleID: nil, executable: nil, inDock: dock) }
        let apps = [app("Alpha Chrome", dock: true), app("Beta Chrome", dock: true), app("Chromium", dock: false), app("Chromebar", dock: false)]
        XCTAssertEqual(AppMatch.pick("chrome", in: apps), .several([0, 1]))
        XCTAssertEqual(AppMatch.pick("chrome", in: apps + [app("Chrome", dock: false)]), .one(4))
    }

    // An exact match in the Dock always wins, and a Dock app beats a menu bar one.
    func testExactAndDockComeFirst() {
        forAll(zip(query, G.array(app, max: 6))) { q, apps in
            let result = AppMatch.pick(q, in: apps)
            if let i = apps.indices.first(where: { apps[$0].inDock && exact(q, apps[$0]) }) {
                return result == .one(i) ? nil : "exact Dock match \(i) lost to \(result)"
            }
            if let i = apps.indices.first(where: { !apps[$0].inDock && exact(q, apps[$0]) }) {
                return result == .one(i) ? nil : "exact menu bar match \(i) lost to \(result)"
            }
            if apps.contains(where: { $0.inDock && matches(q, $0) }), case .one(let i) = result, !apps[i].inDock,
               !exact(q, apps[i]) {
                return "a menu bar app beat a Dock match"
            }
            return nil
        }
    }

    // Case doesn't matter, and it's the same answer every time.
    func testCaseBlindAndDeterministic() {
        forAll(zip(query, G.array(app, max: 6))) { q, apps in
            let a = AppMatch.pick(q, in: apps)
            return a == AppMatch.pick(q.uppercased(), in: apps) && a == AppMatch.pick(q, in: apps)
        }
    }

    // The shortest-name rule only picks one when it starts every other hit's name, so it
    // never chooses between two apps that are really different.
    func testShortestNameOnlyWinsAsAPrefix() {
        forAll(zip(query, G.array(app, max: 6))) { q, apps in
            guard case .one(let i) = AppMatch.pick(q, in: apps), !exact(q, apps[i]) else { return nil }
            let tier = apps.indices.filter { apps[$0].inDock == apps[i].inDock && matches(q, apps[$0]) }
            let name = apps[i].name.lowercased()
            return tier.allSatisfy { apps[$0].name.lowercased().hasPrefix(name) } ? nil : "\(apps[i].name) isn't a prefix of every hit"
        }
    }
}

final class MenuShortcutProperties: XCTestCase {
    private let combo = zip(G.element(["n", "N", "g", "/", "delete", "up", "é"]), G.int(0...127), zip(G.bool, G.bool), zip(G.bool, G.bool))

    // A combo with no cmd, option or control is never a menu shortcut; any other one
    // matches the item AX would describe for it, in either case, and only that item.
    func testACombosMatchesItsOwnItemOnly() {
        forAll(zip(combo, G.element([0, 1, 2, 4, 8, 9, 15]))) { c, otherMods in
            let (key, code, (cmd, shift), (option, control)) = c
            guard let s = MenuShortcut(key: key, keyCode: code, cmd: cmd, shift: shift, option: option, control: control) else {
                return cmd || option || control ? "dropped a real combo" : nil
            }
            if !(cmd || option || control) { return "plain key became a shortcut" }
            let mods = (cmd ? 0 : 8) | (shift ? 1 : 0) | (option ? 2 : 0) | (control ? 4 : 0)
            if s.modifiers != mods { return "modifiers \(s.modifiers) != \(mods)" }
            let char = key.count == 1 ? key.uppercased() : nil
            if !s.matches(char: char, modifiers: mods == 0 ? nil : mods, virtualKey: char == nil ? code : nil) { return "missed its item" }
            if otherMods != mods && s.matches(char: char, modifiers: otherMods, virtualKey: code) { return "matched other modifiers" }
            if char == nil && s.matches(char: nil, modifiers: mods, virtualKey: code + 1) { return "matched another key" }
            return nil
        }
    }
}

final class KeyEventProperties: XCTestCase {
    // The left-key bits are only ever added, and only for modifiers that are down.
    func testLeftKeysOnlyAddBitsForHeldModifiers() {
        let all: [CGEventFlags] = [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskAlphaShift, .maskSecondaryFn]
        forAll(G.array(G.element(all), max: 6)) { picked in
            let f = CGEventFlags(picked)
            let left = f.withLeftKeys
            if !left.contains(f) { return "dropped a flag" }
            let added = left.rawValue & ~f.rawValue
            let expect: UInt64 = (f.contains(.maskControl) ? 0x1 : 0) | (f.contains(.maskShift) ? 0x2 : 0)
                | (f.contains(.maskCommand) ? 0x8 : 0) | (f.contains(.maskAlternate) ? 0x20 : 0)
            return added == expect & ~f.rawValue && left.withLeftKeys == left ? nil : "added \(added)"
        }
    }

    // Typed text carries no held modifier, whatever the event had.
    func testTextNeverCarriesHeldModifiers() {
        let flags = G.array(G.element([CGEventFlags.maskCommand, .maskShift, .maskAlternate, .maskControl, .maskNonCoalesced]), max: 4)
        forAll(zip(G.element(Array("aZ1?é😀 ")), flags), count: min(Property.count, 200)) { ch, held in
            guard let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true) else { return true }
            e.flags = CGEventFlags(held)
            let out = KeyEvent.text(ch, on: e)
            return out.flags.intersection(.modifiers).isEmpty && out.flags.contains(.maskNonCoalesced) == held.contains(.maskNonCoalesced)
        }
    }
}

final class RefProperties: XCTestCase {
    // The same as the regular expressions it replaced, ^e\d+$ and ^w\d+$, on ASCII.
    func testRefsAreALetterAndDigits() {
        let word = G.oneOf([G.string("ew0123456789 x-", max: 6), G.int(0...100_000).map { "e\($0)" }, G.int(0...999).map { "w\($0)" }])
        forAll(word) { s in
            Ref.isElement(s) == (s.range(of: #"^e[0-9]+$"#, options: .regularExpression) != nil)
                && Ref.isWindow(s) == (s.range(of: #"^w[0-9]+$"#, options: .regularExpression) != nil)
        }
        XCTAssertFalse(Ref.isElement("e٣"))
        XCTAssertFalse(Ref.isElement("e"))
        XCTAssertFalse(Ref.isWindow("W3"))
    }
}
