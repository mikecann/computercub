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
        let scale = G.element([1, 2, 1.5, 0.37, 1.1428] as [CGFloat])
        let gen = zip(rect, zip(G.double(-200...200), G.double(-200...200)), zip(scale, scale), zip(G.int(1...2400), G.int(1...1600)))
        forAll(gen) { el, o, sc, pic in
            let origin = CGPoint(x: o.0, y: o.1), picture = CGSize(width: pic.0, height: pic.1), s = CGSize(width: sc.0, height: sc.1)
            for bad in [CGFloat.nan, .infinity] {
                if ShotMap.crop(CGRect(x: el.minX, y: el.minY, width: bad, height: el.height), origin: origin, scale: s, picture: picture) != nil
                    || ShotMap.crop(el, origin: origin, scale: CGSize(width: bad, height: 1), picture: picture) != nil { return "a non-finite crop wasn't refused" }
            }
            guard let r = ShotMap.crop(el, origin: origin, scale: s, picture: picture) else {
                let raw = CGRect(x: (el.minX - origin.x) * s.width, y: (el.minY - origin.y) * s.height, width: el.width * s.width, height: el.height * s.height).integral
                return raw.intersection(CGRect(origin: .zero, size: picture)).isEmpty ? nil : "dropped a crop that's in the picture"
            }
            if r.minX < 0 || r.minY < 0 || r.maxX > picture.width || r.maxY > picture.height { return "\(r) leaves the picture" }
            if r.minX != r.minX.rounded() || r.width != r.width.rounded() { return "\(r) isn't whole pixels" }
            let corner = CGPoint(x: origin.x + r.minX / s.width, y: origin.y + r.minY / s.height)
            let insideX = el.minX >= origin.x, insideY = el.minY >= origin.y
            if insideX && abs(corner.x - el.minX) > 1 / s.width { return "corner x \(corner.x) vs \(el.minX)" }
            if insideY && abs(corner.y - el.minY) > 1 / s.height { return "corner y \(corner.y) vs \(el.minY)" }
            // Running off the top or left, the kept part starts at the picture's edge.
            if !insideX && r.minX != 0 { return "off the left but starts at \(r.minX)" }
            if !insideY && r.minY != 0 { return "off the top but starts at \(r.minY)" }
            return nil
        }
    }
}

// A shot as Shot.capture takes it: of the window and any menus hanging off it (`area`, in
// points), at the display's scale, shrunk to fit --max, each side rounded on its own, and
// maybe cropped to an element. The truth about each pixel is worked out here from those
// numbers alone, not from ShotMap, so the map is checked against what the picture shows.
private struct Taken {
    let window: CGSize
    let hang: (left: Int, right: Int, top: Int, below: Int)
    let picture: CGSize  // the whole capture, in pixels
    let crop: CGRect  // the pixels kept
    let map: ShotMap
    let over: CGRect?  // a popover floating over the window, in window points

    var area: CGSize {
        CGSize(width: window.width + CGFloat(hang.left + hang.right), height: window.height + CGFloat(hang.top + hang.below))
    }

    // Where pixel column or row `i` of the kept picture lies, in window points.
    func across(_ i: Int) -> (CGFloat, CGFloat) {
        let w = area.width / picture.width, c = crop.minX + CGFloat(i)
        return (-CGFloat(hang.left) + c * w, -CGFloat(hang.left) + (c + 1) * w)
    }
    func down(_ i: Int) -> (CGFloat, CGFloat) {
        let h = area.height / picture.height, r = crop.minY + CGFloat(i)
        return (-CGFloat(hang.top) + r * h, -CGFloat(hang.top) + (r + 1) * h)
    }

    static let gen: Gen<Taken?> = {
        let side = G.oneOf([G.int(0...3), G.int(0...400)])
        let spot = zip(G.double(0...1), G.double(0...1))
        return zip(zip(G.int(40...3000), G.int(40...3000)), zip(zip(side, side), zip(side, side)),
                   zip(G.oneOf([G.just(1600), G.int(16...3000)]), G.element([1, 2, 1.5] as [CGFloat]), G.bool),
                   zip(G.optional(zip(spot, spot)), G.optional(zip(spot, spot)))).map { win, hangs, shot, extra in
            let (crop, popover) = extra
            let ((left, right), (top, below)) = hangs
            let (maxSide, display, menus) = shot
            let window = CGSize(width: win.0, height: win.1)
            let hang = menus ? (left, right, top, below) : (0, 0, 0, 0)
            let area = CGSize(width: window.width + CGFloat(hang.0 + hang.1), height: window.height + CGFloat(hang.2 + hang.3))
            var size = CGSize(width: area.width * display, height: area.height * display)
            let long = max(size.width, size.height)
            if long > CGFloat(maxSide) { size = CGSize(width: size.width * CGFloat(maxSide) / long, height: size.height * CGFloat(maxSide) / long) }
            let picture = CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded()))
            let s = ShotMap.scale(picture: picture, covering: area)
            var corner = CGPoint(x: -CGFloat(hang.0), y: -CGFloat(hang.2)), kept = CGRect(origin: .zero, size: picture)
            if let ((x, y), (w, h)) = crop {
                let el = CGRect(x: corner.x + x * area.width, y: corner.y + y * area.height, width: w * area.width, height: h * area.height)
                guard let r = ShotMap.crop(el, origin: corner, scale: s, picture: picture) else { return nil }
                corner = CGPoint(x: corner.x + r.minX / s.width, y: corner.y + r.minY / s.height)
                kept = r
            }
            // A popover over the window: only in a shot with its menus, like Shot.capture.
            let over = menus ? popover.map { p, q in
                CGRect(x: p.0 * window.width, y: p.1 * window.height, width: q.0 * window.width / 2, height: q.1 * window.height / 2)
            } : nil
            let map = ShotMap(origin: corner, scale: s, size: kept.size, windowSize: window, covered: over.map { [$0] } ?? [])
            return Taken(window: window, hang: (hang.0, hang.1, hang.2, hang.3), picture: picture, crop: kept, map: map, over: over)
        }
    }()
}

final class ShotPixelProperties: XCTestCase {
    // A pixel is taken for the window exactly when all of it shows the window, wherever
    // in the pixel the agent points: never one that's even partly a menu off any side,
    // whatever the rounding, --max or crop; never refuses one that's all window.
    func testAPixelIsTheWindowsExactlyWhenItShowsOnlyTheWindow() {
        forAll(zip(Taken.gen, zip(G.double(0...1), G.double(0...1)))) { taken, frac in
            guard let t = taken else { return nil }
            let cols = Int(t.crop.width), rows = Int(t.crop.height)
            let xs = Set(stride(from: 0, to: cols, by: max(1, cols / 23)) + [cols - 1])
            let ys = Set(stride(from: 0, to: rows, by: max(1, rows / 23)) + [rows - 1])
            for i in xs { for j in ys {
                let (x0, x1) = t.across(i), (y0, y1) = t.down(j)
                let x = Double(i) + frac.0 * 0.999, y = Double(j) + frac.1 * 0.999
                let accepted = t.map.inWindow(x: x, y: y)
                let pixel = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
                let popover = t.over.map { $0.intersection(pixel) }
                let menu = x0 < -1e-4 || y0 < -1e-4 || x1 > t.window.width + 1e-4 || y1 > t.window.height + 1e-4
                    || popover.map { !$0.isNull && $0.width > 1e-4 && $0.height > 1e-4 } == true
                let window = x0 > -1e-9 && y0 > -1e-9 && x1 < t.window.width - 1e-9 + 1e-6 && y1 < t.window.height - 1e-9 + 1e-6
                    && popover.map { $0.isNull || $0.width < 1e-8 || $0.height < 1e-8 } != false
                if accepted && menu { return "pixel \(i),\(j) (\(x0)–\(x1), \(y0)–\(y1)) shows a menu but was taken for the window" }
                if !accepted && window && !menu { return "pixel \(i),\(j) (\(x0)–\(x1), \(y0)–\(y1)) is all window but was refused" }
                // And the click lands inside the window, in that pixel.
                if accepted {
                    let c = t.map.clamped(t.map.point(x: x, y: y))
                    if c.x < 0 || c.y < 0 || c.x >= t.window.width || c.y >= t.window.height { return "clamped \(c) outside \(t.window)" }
                    if c.x < x0 - 0.51 || c.x > x1 + 1e-6 || c.y < y0 - 0.51 || c.y > y1 + 1e-6 { return "pixel \(i),\(j) lands at \(c), not in \(x0)–\(x1), \(y0)–\(y1)" }
                }
            } }
            // A window a point smaller now: an accepted click still lands inside it.
            if let i = xs.max(), let j = ys.max(), t.map.inWindow(x: Double(i), y: Double(j)) {
                let now = CGSize(width: t.window.width - 1, height: t.window.height - 1)
                let c = t.map.clamped(t.map.point(x: Double(i) + 0.99, y: Double(j) + 0.99), to: now)
                if c.x >= now.width || c.y >= now.height || c.x < 0 || c.y < 0 { return "clamped \(c) outside the window now, \(now)" }
            }
            // With no menus, every pixel is the window's, edges included.
            if t.hang == (0, 0, 0, 0), t.over == nil, !(xs.allSatisfy { i in ys.allSatisfy { t.map.inWindow(x: Double(i), y: Double($0)) } }) {
                return "a whole-window shot refused one of its own pixels"
            }
            return nil
        }
    }

    // The cases the reviews found (4 Dec 2026), each a pixel that's mostly or partly menu.
    func testTheReviewsCases() {
        func map(window: CGSize, area: CGSize, picture: CGSize, left: CGFloat = 0) -> ShotMap {
            ShotMap(origin: CGPoint(x: -left, y: 0), scale: ShotMap.scale(picture: picture, covering: area), size: picture, windowSize: window)
        }
        // A 400×1400 window, a menu a point off its right: a 458×1600 shot. Column 457 is
        // all menu, 456 straddles the edge, 455 is the window's.
        let thin = map(window: CGSize(width: 400, height: 1400), area: CGSize(width: 401, height: 1400), picture: CGSize(width: 458, height: 1600))
        XCTAssertFalse(thin.inWindow(x: 457.5, y: 200))
        XCTAssertFalse(thin.inWindow(x: 457, y: 200))
        XCTAssertFalse(thin.inWindow(x: 456, y: 200))
        XCTAssertTrue(thin.inWindow(x: 455, y: 200))
        // Shrunk to 100 pixels across a 502-point area, a pixel is 5 points: column 79
        // reaches past the 401-point window.
        let shrunk = map(window: CGSize(width: 401, height: 600), area: CGSize(width: 502, height: 600), picture: CGSize(width: 100, height: 120))
        XCTAssertFalse(shrunk.inWindow(x: 79, y: 60))
        XCTAssertTrue(shrunk.inWindow(x: 78.9, y: 60))
        // A menu 4 points off the left: column 0 is mostly menu, even at 0.9.
        let left = map(window: CGSize(width: 496, height: 600), area: CGSize(width: 500, height: 600), picture: CGSize(width: 100, height: 120), left: 4)
        XCTAssertFalse(left.inWindow(x: 0.9, y: 60))
        XCTAssertTrue(left.inWindow(x: 1, y: 60))
        // A 301-point menu off the left of a 300×1400 window: column 344 starts just
        // before the window.
        let wide = map(window: CGSize(width: 300, height: 1400), area: CGSize(width: 601, height: 1400), picture: CGSize(width: 687, height: 1600), left: 301)
        XCTAssertFalse(wide.inWindow(x: 344, y: 200))
        XCTAssertTrue(wide.inWindow(x: 345, y: 200))
    }
}
