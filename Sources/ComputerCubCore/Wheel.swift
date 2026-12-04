import CoreGraphics

// Scroll wheel amounts, in lines (up is positive, as CGEvent has it).
public enum Wheel {
    // Lines to scroll `points` of a window. Any AX height gives an answer: Int32 of a
    // non-finite or huge one traps, and the cap keeps a bogus one to a few seconds of bursts.
    public static let most: Int32 = 1000
    public static func lines(_ points: CGFloat, perLine: CGFloat, up: Bool) -> Int32 {
        let n = (points / perLine).rounded()
        let clamped = n.isFinite ? Int32(min(max(n, 0), CGFloat(most))) : 0
        return up ? clamped : -clamped
    }

    // A scroll in bursts of a few lines, as a wheel sends them, not one big jump.
    public static func bursts(_ lines: Int32, size: Int32 = 5) -> [Int32] {
        let size = max(1, size)
        var out: [Int32] = [], left = lines
        while left != 0 {
            let n = left > 0 ? min(left, size) : max(left, -size)
            out.append(n)
            left -= n
        }
        return out
    }
}
