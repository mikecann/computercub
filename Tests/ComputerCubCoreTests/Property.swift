import Foundation
import XCTest

// A small seeded property tester with shrinking, so the core's rules get thousands of
// random cases instead of the few we thought of. Generators draw numbers from a tape;
// a failing case is shrunk by cutting and lowering the tape and drawing again, so every
// generator built from these shrinks without its own shrink code (Hypothesis's trick).
//
// CUB_PROP_COUNT sets cases per property (default 300); CUB_PROP_SEED a seed, or "random".
// A failure prints the seed and the smallest case it found, so it can be run again.

struct Tape {
    private(set) var raw: [UInt64]
    private var at = 0
    private var rng: UInt64?

    init(seed: UInt64) { raw = []; rng = seed }
    init(replay: [UInt64]) { raw = replay; rng = nil }

    // A number below `bound` (any number for 0). Past the end of a replayed tape it's 0,
    // which every generator takes as its simplest value.
    mutating func draw(_ bound: UInt64 = 0) -> UInt64 {
        let r: UInt64
        if var s = rng {
            // SplitMix64.
            s &+= 0x9E37_79B9_7F4A_7C15
            rng = s
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            r = z ^ (z >> 31)
            raw.append(r)
        } else {
            r = at < raw.count ? raw[at] : 0
        }
        at += 1
        return bound == 0 ? r : r % bound
    }
}

struct Gen<T> {
    let run: (inout Tape) -> T

    func map<U>(_ f: @escaping (T) -> U) -> Gen<U> { Gen<U> { f(run(&$0)) } }
    func flatMap<U>(_ f: @escaping (T) -> Gen<U>) -> Gen<U> { Gen<U> { t in f(run(&t)).run(&t) } }
}

enum G {
    static func just<T>(_ v: T) -> Gen<T> { Gen { _ in v } }
    static let bool = Gen<Bool> { $0.draw(2) == 1 }

    // Any Int, small ones (by size, either sign) first.
    static let anyInt = Gen<Int> { t in
        let r = t.draw()
        return Int(bitPattern: UInt(r >> 1)) ^ -Int(r & 1)
    }

    // Every value in the range, shrinking toward 0 when the range has it (0, 1, -1, 2,
    // -2 and so on, then the longer side's rest), otherwise toward the low end.
    static func int(_ r: ClosedRange<Int>) -> Gen<Int> {
        Gen { t in
            // In wrapping arithmetic, so even Int.min...Int.max (a size of 0: any draw) fits.
            let size = UInt64(bitPattern: Int64(r.upperBound &- r.lowerBound)) &+ 1
            let raw = t.draw(size)
            guard r.contains(0), r.lowerBound > Int.min / 2, r.upperBound < Int.max / 2 else { return r.lowerBound &+ Int(bitPattern: UInt(raw)) }
            let v = Int(raw)
            let neg = -r.lowerBound, pos = r.upperBound, both = min(neg, pos)
            if v <= 2 * both { return v % 2 == 1 ? (v + 1) / 2 : -(v / 2) }
            return pos > neg ? both + (v - 2 * both) : -(both + (v - 2 * both))
        }
    }

    // Toward 0 too; mostly round numbers, sometimes fractions.
    static func double(_ r: ClosedRange<Double>) -> Gen<Double> {
        Gen { t in
            let unit = Double(t.draw(1 << 53)) / Double(1 << 53)
            let v = r.lowerBound + unit * (r.upperBound - r.lowerBound)
            let snap = t.draw(4) != 3
            let out = snap ? v.rounded() : v
            return r.contains(0) && t.draw(8) == 0 ? 0 : min(max(out, r.lowerBound), r.upperBound)
        }
    }

    static func element<T>(_ xs: [T]) -> Gen<T> {
        precondition(!xs.isEmpty)
        return Gen { xs[Int($0.draw(UInt64(xs.count)))] }
    }

    static func oneOf<T>(_ gs: [Gen<T>]) -> Gen<T> {
        Gen { t in gs[Int(t.draw(UInt64(gs.count)))].run(&t) }
    }

    static func array<T>(_ g: Gen<T>, max: Int = 8) -> Gen<[T]> {
        Gen { t in
            let n = Int(t.draw(UInt64(max + 1)))
            return (0..<n).map { _ in g.run(&t) }
        }
    }

    static func string(_ alphabet: String, max: Int = 8) -> Gen<String> {
        array(element(Array(alphabet)), max: max).map { String($0) }
    }

    static func optional<T>(_ g: Gen<T>) -> Gen<T?> {
        Gen { t in t.draw(4) == 0 ? nil : g.run(&t) }
    }
}

func zip<A, B>(_ a: Gen<A>, _ b: Gen<B>) -> Gen<(A, B)> { Gen { t in (a.run(&t), b.run(&t)) } }
func zip<A, B, C>(_ a: Gen<A>, _ b: Gen<B>, _ c: Gen<C>) -> Gen<(A, B, C)> {
    Gen { t in (a.run(&t), b.run(&t), c.run(&t)) }
}
func zip<A, B, C, D>(_ a: Gen<A>, _ b: Gen<B>, _ c: Gen<C>, _ d: Gen<D>) -> Gen<(A, B, C, D)> {
    Gen { t in (a.run(&t), b.run(&t), c.run(&t), d.run(&t)) }
}

enum Property {
    // At least one: 0 would pass every property without trying any.
    static var count: Int { max(1, ProcessInfo.processInfo.environment["CUB_PROP_COUNT"].flatMap(Int.init) ?? 300) }

    static func seed(for name: String) -> UInt64 {
        let env = ProcessInfo.processInfo.environment["CUB_PROP_SEED"]
        if env == "random" { return UInt64.random(in: 0...UInt64.max) }
        if let s = env.flatMap(UInt64.init) { return s }
        // FNV-1a of the name: fixed per property, unlike hashValue.
        return name.utf8.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }
}

// Checks `holds` on `count` cases. A case fails when `holds` returns a message (nil means
// it held). The smallest failing case found is reported with its seed.
func forAll<T>(
    _ gen: Gen<T>, count: Int = Property.count, _ name: String = #function,
    file: StaticString = #filePath, line: UInt = #line,
    _ holds: (T) -> String?
) {
    let base = Property.seed(for: name)
    for i in 0..<count {
        let seed = base &+ UInt64(i) &* 0x9E37_79B9_7F4A_7C15
        var tape = Tape(seed: seed)
        let value = gen.run(&tape)
        guard let message = holds(value) else { continue }
        let (small, why) = shrink(tape.raw, gen, holds) ?? (value, message)
        XCTFail("\(name) failed (seed \(seed), case \(i)): \(why)\n  smallest: \(small)", file: file, line: line)
        return
    }
}

func forAll<T>(
    _ gen: Gen<T>, count: Int = Property.count, _ name: String = #function,
    file: StaticString = #filePath, line: UInt = #line,
    _ holds: (T) -> Bool
) {
    forAll(gen, count: count, name, file: file, line: line) { holds($0) ? nil : "property is false" }
}

private func shrink<T>(_ start: [UInt64], _ gen: Gen<T>, _ holds: (T) -> String?) -> (T, String)? {
    func failing(_ raw: [UInt64]) -> (T, String)? {
        var t = Tape(replay: raw)
        let v = gen.run(&t)
        return holds(v).map { (v, $0) }
    }
    // Shortlex order, so every accepted step is smaller and the loop ends.
    func smaller(_ a: [UInt64], _ b: [UInt64]) -> Bool {
        a.count != b.count ? a.count < b.count : a.lexicographicallyPrecedes(b)
    }
    var best = start
    var found = failing(best)
    var budget = 5000
    var improved = true
    func attempt(_ c: [UInt64]) -> Bool {
        guard budget > 0, smaller(c, best) else { return false }
        budget -= 1
        guard let f = failing(c) else { return false }
        best = c
        found = f
        return true
    }
    while improved && budget > 0 {
        improved = false
        for size in [8, 4, 2, 1] {
            var i = 0
            while i + size <= best.count {
                var c = best
                c.removeSubrange(i..<(i + size))
                if attempt(c) { improved = true } else { i += 1 }
            }
        }
        for i in best.indices where best[i] != 0 {
            for v in [0, best[i] / 2, best[i] - 1] where v < best[i] {
                var c = best
                c[i] = v
                if attempt(c) { improved = true; break }
            }
            // Binary search down when halving overshoots.
            var lo: UInt64 = 0, hi = best[i]
            while lo + 1 < hi && budget > 0 {
                let mid = lo + (hi - lo) / 2
                var c = best
                c[i] = mid
                if attempt(c) { hi = mid; improved = true } else { lo = mid }
            }
        }
    }
    return found
}
