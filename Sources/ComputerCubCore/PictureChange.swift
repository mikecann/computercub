import CoreGraphics

// Whether a scroll did anything, from two small greyscale pictures of a window (one byte
// a pixel, `width` across). More than a sliver has to change: a clock ticking over or a
// cursor blinking shouldn't count. `part` (fractions of the picture, 0 to 1) narrows it
// to one spot, such as a small list in a big window that would otherwise be under the sliver.
public enum PictureChange {
    public static func moved(_ a: [UInt8], _ b: [UInt8], width: Int, part: CGRect? = nil) -> Bool {
        guard a.count == b.count, !a.isEmpty, width > 0 else { return a != b }
        var idx = Array(a.indices)
        if let part {
            // Clamped to the picture first: a rect off it, inverted or not a number
            // (AX frames can be anything) used to trap converting to Int.
            func span(_ lo: CGFloat, _ hi: CGFloat, _ n: Int) -> Range<Int> {
                func at(_ f: CGFloat) -> CGFloat { f.isNaN ? 0 : min(max(f, 0), 1) * CGFloat(n) }
                let start = Int(at(lo))
                return start..<min(n, max(start + 1, Int(at(hi).rounded(.up))))
            }
            let xs = span(part.minX, part.maxX, width), ys = span(part.minY, part.maxY, a.count / width)
            let spot = ys.flatMap { y in xs.map { y * width + $0 } }
            if !spot.isEmpty { idx = spot }
        }
        let changed = idx.filter { abs(Int(a[$0]) - Int(b[$0])) > 24 }.count
        return Double(changed) / Double(idx.count) > 0.03
    }

    // The part of the window to watch when scrolling over an element: its column, top to
    // bottom, at least an eighth of the window wide. Not just the element's own box, which
    // can stay still while the list it's part of moves (a fixed header button, or rows
    // that look alike), but still narrow enough that a small list in it counts.
    public static func column(of element: CGRect, in window: CGRect) -> CGRect {
        guard window.width > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let w = max(element.width / window.width, 0.125)
        let mid = (element.midX - window.minX) / window.width
        let x = min(max(0, mid - w / 2), max(0, 1 - w))
        return CGRect(x: x, y: 0, width: min(1, w), height: 1)
    }

    // Its band, side to side, a quarter of the window tall: for the row buttons in a gutter
    // that look alike, where it's the labels beside them that change.
    public static func band(of element: CGRect, in window: CGRect) -> CGRect {
        guard window.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let h = max(element.height / window.height, 0.25)
        let mid = (element.midY - window.minY) / window.height
        let y = min(max(0, mid - h / 2), max(0, 1 - h))
        return CGRect(x: 0, y: y, width: 1, height: min(1, h))
    }
}
