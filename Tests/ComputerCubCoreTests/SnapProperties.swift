import CoreGraphics
import XCTest
@testable import ComputerCubCore

// Snapshot lines from a small vocabulary, so repeats and reorders come up often.
private let line = G.element(["e1 button \"OK\"", "e2 row \"Notes\"", "[menu]", "## Settings", "\"Saved\"", "e3 textbox \"Name\" = \"a\"", "… 3 more"])
private let lines = G.array(line, max: 12)
// A look and the next one: mostly the first one edited (rows swapped, added, dropped or
// repeated), as windows really change, so reorders and repeats come up all the time.
private let looks = G.oneOf([zip(lines, lines), zip(lines, G.array(zip(G.int(0...3), G.int(0...11), G.int(0...11), line), max: 4)).map { before, edits in
    var after = before
    for (op, i, j, l) in edits {
        switch op {
        case 0 where !after.isEmpty: after.swapAt(i % after.count, j % after.count)
        case 1: after.insert(l, at: i % (after.count + 1))
        case 2 where !after.isEmpty: after.remove(at: i % after.count)
        case 3 where !after.isEmpty: after.insert(after[i % after.count], at: j % (after.count + 1))
        default: break
        }
    }
    return (before, after)
}])

private func counts(_ xs: [String]) -> [String: Int] { xs.reduce(into: [:]) { $0[$1, default: 0] += 1 } }

final class SnapDiffProperties: XCTestCase {
    // "(no change)" exactly when nothing changed, order included.
    func testNoChangeOnlyWhenTheLinesAreTheSame() {
        forAll(looks) { a, b in
            (SnapDiff.diff(a, b).text == "(no change)") == (a == b)
        }
    }

    // A diff, taken off the last look, gives exactly the new lines (as a multiset), and
    // says how many stayed; otherwise it's the whole new list.
    func testADiffAppliedToTheLastLookGivesTheNewOne() {
        forAll(looks) { before, after in
            let d = SnapDiff.diff(before, after)
            if d.full { return d.text == after.joined(separator: "\n") ? nil : "full isn't the list" }
            if d.text == "(no change)" { return nil }
            var body = d.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let tail = body.popLast(), tail.hasPrefix("(") else { return "no unchanged count" }
            var have = counts(before)
            var added = 0
            for l in body {
                if l.hasPrefix("- ") { have[String(l.dropFirst(2)), default: 0] -= 1 }
                else if l.hasPrefix("+ ") { have[String(l.dropFirst(2)), default: 0] += 1; added += 1 }
                else { return "stray line \(l)" }
            }
            if have.filter({ $0.value != 0 }) != counts(after) { return "applying it doesn't give the new look" }
            if have.values.contains(where: { $0 < 0 }) { return "removed a line that wasn't there" }
            if tail != "(\(after.count - added) unchanged)" { return "wrong count \(tail)" }
            // Only worth it when it's shorter than the list.
            return body.joined(separator: "\n").count < after.joined(separator: "\n").count ? nil : "diff longer than the list"
        }
    }

    func testTheFirstLookIsTheWholeList() {
        forAll(lines) { after in
            let d = SnapDiff.diff(nil, after)
            return d.full && d.text == after.joined(separator: "\n")
        }
    }

    // The two found by the property: a repeated line, and a sort.
    func testARepeatedLineAndASortBothShow() {
        let before = ["[dialog]", "e1 button \"OK\"", "e2 row \"a\"", "e3 row \"b\"", "e4 row \"c\""]
        XCTAssertEqual(SnapDiff.diff(before, before + ["e1 button \"OK\""]).text.split(separator: "\n").first, "+ e1 button \"OK\"")
        let sorted = ["[dialog]", "e1 button \"OK\"", "e4 row \"c\"", "e3 row \"b\"", "e2 row \"a\""]
        XCTAssertEqual(SnapDiff.diff(before, sorted).full, true)
    }
}

final class LastLooksProperties: XCTestCase {
    // A look is only ever the baseline for the same window, session and --all, and it's
    // the latest such one; any other look is no baseline at all.
    func testALookOnlyCountsForWhoSawItAndHow() {
        let op = zip(G.int(0...2), G.optional(G.int(0...2)), G.bool, lines)
        forAll(zip(G.array(op, max: 10), G.int(0...2), G.optional(G.int(0...2)), G.bool)) { ops, w, s, all in
            var looks = LastLooks<Int, Int>()
            var last: (lines: [String], session: Int?, all: Bool)?
            for (win, session, a, l) in ops {
                looks.saw(l, in: win, session: session, all: a)
                if win == w { last = (l, session, a) }
            }
            let got = looks.lines(w, session: s, all: all)
            guard let last, last.session == s, last.all == all else { return got == nil ? nil : "a baseline from someone else" }
            return got == last.lines ? nil : "not the latest look"
        }
    }
}

final class NumberProperties: XCTestCase {
    private let word = G.oneOf([
        G.int(-5000...5000).map { String($0) },
        G.double(-5000...5000).map { String($0) },
        G.element(["inf", "-inf", "nan", "1e20", "-1e300", "1e400", "x", "", "0x10", " 5", "5px", "+3"]),
    ])

    // Only finite numbers, all of them, and only as many as asked for.
    func testParseTakesFiniteNumbersOnly() {
        forAll(zip(G.array(word, max: 5), G.element([[2], [4], [2, 4]] as [Set<Int>]))) { words, counts in
            let v = Numbers.parse(words, counts: counts)
            let ok = counts.contains(words.count) && words.allSatisfy { Double($0)?.isFinite == true }
            if ok != (v != nil) { return "parsed \(String(describing: v)) from \(words)" }
            return v.map { $0 == words.map { Double($0)! } } ?? true ? nil : "values changed"
        }
    }

    // Echoing any number back never traps, and whole ones come back without ".0".
    func testFormatNeverTrapsAndReadsBack() {
        let any = G.oneOf([G.double(-1e18...1e18), G.element([Double.infinity, -.infinity, .nan, 1e20, -1e300, 9.2e18, 0.5, -0.0])])
        forAll(any) { v in
            let s = Numbers.format(v)
            if v.isNaN { return s == "nan" ? nil : s }
            if v == v.rounded(), abs(v) < 1e15, s.contains(".") { return "\(s) for a whole number" }
            return Double(s) == v ? nil : "\(s) doesn't read back as \(v)"
        }
    }

    func testSecondsAreFiniteAndNotNegative() {
        forAll(word) { w in
            let s = Numbers.seconds(w)
            let d = Double(w)
            return s == (d.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil })
        }
    }
}

final class ShotCropProperties: XCTestCase {
    // The kept pixels are always inside the picture, and the map made from them puts the
    // picture's top-left at the element's top-left whenever the element starts inside it.
    func testCropStaysInThePictureAndMapsBack() {
        let rect = zip(G.double(-400...1600), G.double(-400...1600), G.double(0...800), G.double(0...800))
            .map { CGRect(x: $0, y: $1, width: $2, height: $3) }
        let gen = zip(rect, zip(G.double(-200...200), G.double(-200...200)), G.element([1, 2, 1.5] as [CGFloat]), zip(G.int(1...2400), G.int(1...1600)))
        forAll(gen) { el, o, scale, pic in
            let origin = CGPoint(x: o.0, y: o.1), picture = CGSize(width: pic.0, height: pic.1)
            guard let r = ShotMap.crop(el, origin: origin, scale: scale, picture: picture) else {
                let raw = CGRect(x: (el.minX - origin.x) * scale, y: (el.minY - origin.y) * scale, width: el.width * scale, height: el.height * scale).integral
                return raw.intersection(CGRect(origin: .zero, size: picture)).isEmpty ? nil : "dropped a crop that's in the picture"
            }
            if r.minX < 0 || r.minY < 0 || r.maxX > picture.width || r.maxY > picture.height { return "\(r) leaves the picture" }
            if r.minX != r.minX.rounded() || r.width != r.width.rounded() { return "\(r) isn't whole pixels" }
            let corner = CGPoint(x: origin.x + r.minX / scale, y: origin.y + r.minY / scale)
            let insideX = (el.minX - origin.x) * scale >= 0, insideY = (el.minY - origin.y) * scale >= 0
            if insideX && abs(corner.x - el.minX) > 1 / scale { return "corner x \(corner.x) vs \(el.minX)" }
            if insideY && abs(corner.y - el.minY) > 1 / scale { return "corner y \(corner.y) vs \(el.minY)" }
            // Running off the top or left, the kept part starts at the picture's edge.
            if !insideX && r.minX != 0 { return "off the left but starts at \(r.minX)" }
            if !insideY && r.minY != 0 { return "off the top but starts at \(r.minY)" }
            return nil
        }
    }
}
