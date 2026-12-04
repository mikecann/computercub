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

private func lcs(_ a: [String], _ b: [String]) -> Int {
    var row = [Int](repeating: 0, count: b.count + 1)
    for x in a {
        var prev = 0
        for (j, y) in b.enumerated() {
            let up = row[j + 1]
            row[j + 1] = x == y ? prev + 1 : max(row[j + 1], row[j])
            prev = up
        }
    }
    return row[b.count]
}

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
            // The lines it calls unchanged kept their order: as many as the longest common
            // run of lines (worked out on its own here) leaves.
            if lcs(before, after) != after.count - added { return "unchanged lines moved but a diff was given" }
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
        // And a sort with a new row too, which +/- alone would hide.
        XCTAssertEqual(SnapDiff.diff(["Alpha", "Beta", "Gamma"], ["Beta", "Alpha", "Gamma", "New"]).full, true)
    }
}

final class LastLooksProperties: XCTestCase {
    // A look is only ever the baseline for the same window, session and --all: the latest
    // such one, while it's among the window's last few kinds of look; never anyone else's.
    func testALookOnlyCountsForWhoSawItAndHow() {
        let op = zip(G.int(0...2), G.optional(G.int(0...2)), G.bool, lines)
        forAll(zip(G.array(op, max: 14), G.int(0...2), G.optional(G.int(0...2)), G.bool)) { ops, w, s, all in
            var looks = LastLooks<Int, Int>()
            // The model: each window's looks, latest last, one per (session, all).
            var model: [Int: [(session: Int?, all: Bool, lines: [String])]] = [:]
            for (win, session, a, l) in ops {
                looks.saw(l, in: win, session: session, all: a)
                var kept = (model[win] ?? []).filter { $0.session != session || $0.all != a }
                kept.append((session, a, l))
                model[win] = Array(kept.suffix(LastLooks<Int, Int>.perWindow))
            }
            let expect = model[w]?.last { $0.session == s && $0.all == all }?.lines
            return looks.lines(w, session: s, all: all) == expect ? nil : "not the latest look of that kind"
        }
    }

    // Taking turns: A, B, A again, and plain, --all, plain, all still get their own diffs.
    func testTurnsKeepEachLook() {
        var looks = LastLooks<Int, Int>()
        looks.saw(["a"], in: 1, session: 1)
        looks.saw(["b"], in: 1, session: 2)
        looks.saw(["all"], in: 1, session: 1, all: true)
        XCTAssertEqual(looks.lines(1, session: 1), ["a"])
        XCTAssertEqual(looks.lines(1, session: 2), ["b"])
        XCTAssertEqual(looks.lines(1, session: 1, all: true), ["all"])
        XCTAssertNil(looks.lines(1, session: 3))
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
        let cases: [(String, Double?)] = [("300", 300), ("0", 0), ("0.5", 0.5), ("1e3", 1000), ("-1", nil), ("-0.1", nil),
                                          ("nan", nil), ("inf", nil), ("1e400", nil), ("", nil), ("5s", nil), (" 5", nil)]
        for (w, want) in cases { XCTAssertEqual(Numbers.seconds(w), want, w) }
        // Whatever it takes, it gives back a finite number of seconds, not below zero.
        forAll(word) { w in Numbers.seconds(w).map { $0.isFinite && $0 >= 0 } ?? true }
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
            for bad in [CGFloat.nan, .infinity] {
                if ShotMap.crop(CGRect(x: el.minX, y: el.minY, width: bad, height: el.height), origin: origin, scale: scale, picture: picture) != nil
                    || ShotMap.crop(el, origin: origin, scale: bad, picture: picture) != nil { return "a non-finite crop wasn't refused" }
            }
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

final class ShotScaleProperties: XCTestCase {
    // A whole-window shot, sized as Shot.capture sizes it (display scale, shrunk to fit
    // --max, each side rounded on its own): every pixel of it, edges included, maps into
    // the window, near where it really is. The bottom row of a default shot of a tall
    // window used to map past the window and be refused as over a menu.
    func testEveryPixelOfAWholeWindowShotLandsInTheWindow() {
        let gen = zip(zip(G.int(40...3000), G.int(40...3000)), G.element([1, 2, 1.5] as [CGFloat]), G.oneOf([G.just(1600), G.int(16...3000)]),
                      zip(G.double(0...1), G.double(0...1)))
        forAll(gen) { win, display, maxSide, spot in
            let window = CGSize(width: win.0, height: win.1)
            var size = CGSize(width: window.width * display, height: window.height * display)
            let long = max(size.width, size.height)
            if long > CGFloat(maxSide) { size = CGSize(width: size.width * CGFloat(maxSide) / long, height: size.height * CGFloat(maxSide) / long) }
            let picture = CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded()))
            let s = ShotMap.scale(picture: picture, covering: window)
            let map = ShotMap(origin: .zero, scale: s, size: picture, windowSize: window)
            // A pixel anywhere, and the last row and column.
            for (x, y) in [((picture.width - 1) * spot.0, (picture.height - 1) * spot.1), (picture.width - 1, picture.height - 1), (0, 0)] {
                guard map.inPicture(x: Double(x), y: Double(y)) else { return "\(x),\(y) not in a \(picture) picture" }
                let p = map.point(x: Double(x), y: Double(y))
                guard map.inWindow(p) else { return "\(x),\(y) of \(picture) maps to \(p), outside \(window)" }
                let c = map.clamped(p)
                if c.x < 0 || c.y < 0 || c.x >= window.width || c.y >= window.height { return "clamped \(c) outside \(window)" }
                // Where it really is, per side.
                let tx = x * window.width / picture.width, ty = y * window.height / picture.height
                if abs(c.x - tx) > 2 / s + 1 || abs(c.y - ty) > 2 / s + 1 { return "\(x),\(y) lands at \(c), not near \(tx),\(ty)" }
            }
            return nil
        }
    }
}

final class ShotOverhangProperties: XCTestCase {
    // A shot with a menu hanging off any side of the window, whole or cropped to a strip
    // of it: a pixel over the menu, even a fraction of a point past the edge, is never
    // taken for the window, however thin the menu and however the sides rounded.
    func testAPixelOverAMenuOffTheEdgeIsRefused() {
        let hang = zip(G.oneOf([G.int(0...3), G.int(0...400)]), G.oneOf([G.int(0...3), G.int(0...400)]))
        let gen = zip(zip(G.int(100...2000), G.int(100...1500)), zip(hang, hang), zip(G.oneOf([G.just(1600), G.int(16...3000)]), G.element([1, 2] as [CGFloat])),
                      G.optional(zip(zip(G.double(0...1), G.double(0...1)), zip(G.double(0...1), G.double(0...1)))))
        forAll(gen) { win, hangs, shot, crop in
            let (maxSide, display) = shot
            let ((left, right), (top, below)) = hangs
            let window = CGSize(width: win.0, height: win.1)
            let area = CGSize(width: window.width + CGFloat(left + right), height: window.height + CGFloat(top + below))
            var size = CGSize(width: area.width * display, height: area.height * display)
            let long = max(size.width, size.height)
            if long > CGFloat(maxSide) { size = CGSize(width: size.width * CGFloat(maxSide) / long, height: size.height * CGFloat(maxSide) / long) }
            let picture = CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded()))
            let s = ShotMap.scale(picture: picture, covering: area)
            var origin = CGPoint(x: -CGFloat(left), y: -CGFloat(top)), pixels = picture
            // An element's shot: a rect anywhere in the area, as Shot.capture crops it.
            if let ((x, y), (w, h)) = crop {
                let el = CGRect(x: origin.x + x * area.width, y: origin.y + y * area.height, width: w * area.width, height: h * area.height)
                guard let r = ShotMap.crop(el, origin: origin, scale: s, picture: picture) else { return nil }
                origin = CGPoint(x: origin.x + r.minX / s, y: origin.y + r.minY / s)
                pixels = r.size
            }
            let map = ShotMap(origin: origin, scale: s, size: pixels, windowSize: window, hangsRight: right > 0, hangsBelow: below > 0)
            let xs = stride(from: 0.0, to: Double(pixels.width), by: max(1, Double(pixels.width) / 37)) + [Double(pixels.width) - 1]
            let ys = stride(from: 0.0, to: Double(pixels.height), by: max(1, Double(pixels.height) / 37)) + [Double(pixels.height) - 1]
            for x in xs { for y in ys {
                let p = map.point(x: x, y: y)
                // Any of the pixel over the menu (a shrunk shot's pixel can span the edge).
                let px = 1 / s
                let overMenu = p.x < 0 || p.y < 0 || (p.x + px > window.width + 1e-6 && right > 0) || (p.y + px > window.height + 1e-6 && below > 0)
                if overMenu && map.inWindow(p) { return "pixel \(x),\(y) is over the menu at \(p) but taken for the window" }
            } }
            return nil
        }
    }

    // Codex's case (4 Dec 2026): a 400×1400 window with a menu one point off its right. The
    // default shot is 458×1600, so the menu is barely over a picture pixel, and rounding
    // made the picture's extent look like the window's own edge.
    func testAThinMenuOffTheRightIsTheMenus() {
        let s = ShotMap.scale(picture: CGSize(width: 458, height: 1600), covering: CGSize(width: 401, height: 1400))
        let map = ShotMap(origin: .zero, scale: s, size: CGSize(width: 458, height: 1600), windowSize: CGSize(width: 400, height: 1400), hangsRight: true)
        XCTAssertFalse(map.inWindow(map.point(x: 457.5, y: 200)))
        XCTAssertTrue(map.inWindow(map.point(x: 456, y: 200)))
        // The same edge with nothing hanging off it keeps its rounding allowance.
        let plain = ShotMap(origin: .zero, scale: s, size: CGSize(width: 458, height: 1600), windowSize: CGSize(width: 400, height: 1400))
        XCTAssertTrue(plain.inWindow(CGPoint(x: 400.3125, y: 200)))
    }

    // Codex's other case: a 401-point window with a popover off its right, shrunk to 100
    // pixels across, so a pixel is about 5 points. Pixel 80 starts at 400 but is mostly
    // popover, so it's refused; the pixel before it is all window.
    func testAShrunkPixelAcrossTheEdgeIsTheMenus() {
        let s = ShotMap.scale(picture: CGSize(width: 100, height: 120), covering: CGSize(width: 500, height: 600))
        let map = ShotMap(origin: .zero, scale: s, size: CGSize(width: 100, height: 120), windowSize: CGSize(width: 401, height: 600), hangsRight: true)
        XCTAssertFalse(map.inWindow(map.point(x: 80, y: 60)))
        XCTAssertTrue(map.inWindow(map.point(x: 79, y: 60)))
    }
}
