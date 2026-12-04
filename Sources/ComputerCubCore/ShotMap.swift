import CoreGraphics
import Foundation

// Turns a spot in a window's last `shot` into a point in the window. Agents read positions
// off the picture, whose pixels aren't the window's points: it's 2x on a Retina display,
// shrunk to fit --max, and may be cropped to one element or widened for an open menu.
public struct ShotMap {
    public let origin: CGPoint  // the picture's top-left, in points from the window's
    public let scale: CGFloat  // picture pixels per point
    public let size: CGSize  // the picture, in pixels
    public let windowSize: CGSize  // the window when it was taken, in points
    // Whether the shot took in a menu or popover hanging off the window's right or bottom.
    // Kept apart from the picture's size, which is rounded and may be cropped, so neither
    // can hide one.
    public let hangsRight: Bool
    public let hangsBelow: Bool

    public init(origin: CGPoint, scale: CGFloat, size: CGSize, windowSize: CGSize, hangsRight: Bool = false, hangsBelow: Bool = false) {
        self.origin = origin
        self.scale = scale
        self.size = size
        self.windowSize = windowSize
        self.hangsRight = hangsRight
        self.hangsBelow = hangsBelow
    }

    public func point(x: Double, y: Double) -> CGPoint {
        CGPoint(x: origin.x + CGFloat(x) / scale, y: origin.y + CGFloat(y) / scale)
    }

    public func inPicture(x: Double, y: Double) -> Bool {
        x >= 0 && y >= 0 && CGFloat(x) < size.width && CGFloat(y) < size.height
    }

    // In the window. At a right or bottom edge with nothing hanging off it, a picture pixel
    // past it counts: the picture's sides are whole pixels, so its last row can reach a
    // fraction of a point past the window. Where a menu hangs off, those pixels are the
    // menu's. Until 4 Dec 2026 that was judged from the picture's extent, which rounding
    // or a crop could bring back inside the window, letting a click on a thin menu land
    // on the window under it.
    public func inWindow(_ p: CGPoint) -> Bool {
        let px = 1 / scale
        func within(_ v: CGFloat, _ side: CGFloat, hangs: Bool) -> Bool {
            // Next to a menu the whole pixel has to be the window's: a shrunk shot's pixel
            // can span the edge, and then it's mostly menu.
            v >= 0 && (hangs ? v + px <= side + 1e-6 : v < side + px)
        }
        return within(p.x, windowSize.width, hangs: hangsRight) && within(p.y, windowSize.height, hangs: hangsBelow)
    }

    // A point inWindow allows, kept just inside the window.
    public func clamped(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), max(0, windowSize.width - 0.5)), y: min(max(p.y, 0), max(0, windowSize.height - 0.5)))
    }

    // Picture pixels per point, from whichever side of the picture has more pixels: each
    // side is rounded to whole pixels on its own, and the short side's rounding is the
    // bigger share of it. Until 4 Dec 2026 it was always the width, so on a tall window
    // (iPhone Mirroring) the bottom of a default 1600-pixel shot mapped past the window
    // and a click there was refused as being over a menu.
    public static func scale(picture: CGSize, covering area: CGSize) -> CGFloat {
        guard area.width > 0, area.height > 0 else { return 0 }
        return picture.height > picture.width ? picture.height / area.height : picture.width / area.width
    }

    // The pixels of a picture to keep for an element's shot: the element's frame (screen
    // points) from the picture's top-left `origin`, at `scale`, trimmed to the picture.
    // CGImage.cropping trims too, and until 4 Dec 2026 the map was made from the untrimmed
    // rect, so a shot of an element running off the window's top put every later click
    // that far below where the agent aimed. nil when nothing of it is in the picture.
    public static func crop(_ element: CGRect, origin: CGPoint, scale: CGFloat, picture: CGSize) -> CGRect? {
        guard scale > 0, scale.isFinite, [element.minX, element.minY, element.width, element.height, origin.x, origin.y].allSatisfy(\.isFinite) else { return nil }
        let r = CGRect(x: (element.minX - origin.x) * scale, y: (element.minY - origin.y) * scale,
                       width: element.width * scale, height: element.height * scale).integral
            .intersection(CGRect(origin: .zero, size: picture))
        return r.isNull || r.isEmpty ? nil : r
    }

    // A resize moves everything in the picture, though a move doesn't: points are relative
    // to the window. Within a point, as AX frames can come back fractional.
    public func stale(windowSize now: CGSize) -> Bool {
        abs(now.width - windowSize.width) > 1 || abs(now.height - windowSize.height) > 1
    }
}
