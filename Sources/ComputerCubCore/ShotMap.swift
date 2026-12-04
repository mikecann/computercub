import CoreGraphics
import Foundation

// Turns a spot in a window's last `shot` into a point in the window. Agents read positions
// off the picture, whose pixels aren't the window's points: it's 2x on a Retina display,
// shrunk to fit --max, and may be cropped to one element or widened for an open menu.
public struct ShotMap {
    public let origin: CGPoint  // the picture's top-left, in points from the window's
    // Picture pixels per point, across and down. Each side of a picture is rounded to whole
    // pixels on its own, so the two differ a little; until 4 Dec 2026 one number did for
    // both, and on the rounded side a click could land a pixel or more from where the
    // agent saw it: past a tall window's bottom, or on the window under a thin menu.
    public let scale: CGSize
    public let size: CGSize  // the picture, in pixels
    public let windowSize: CGSize  // the window when it was taken, in points

    public init(origin: CGPoint, scale: CGSize, size: CGSize, windowSize: CGSize) {
        self.origin = origin
        self.scale = scale
        self.size = size
        self.windowSize = windowSize
    }

    public init(origin: CGPoint, scale: CGFloat, size: CGSize, windowSize: CGSize) {
        self.init(origin: origin, scale: CGSize(width: scale, height: scale), size: size, windowSize: windowSize)
    }

    public func point(x: Double, y: Double) -> CGPoint {
        CGPoint(x: origin.x + CGFloat(x) / scale.width, y: origin.y + CGFloat(y) / scale.height)
    }

    public func inPicture(x: Double, y: Double) -> Bool {
        x >= 0 && y >= 0 && CGFloat(x) < size.width && CGFloat(y) < size.height
    }

    // Whether the picture pixel at x, y is all window. A pixel that's even partly a menu
    // hanging off the window isn't: a click there could be meant for the menu, and it
    // would go to the window under it. A whole-window shot's pixels always are, edges
    // included, as the picture covers the window exactly.
    public func inWindow(x: Double, y: Double) -> Bool {
        func within(_ v: Double, _ origin: CGFloat, _ scale: CGFloat, _ side: CGFloat) -> Bool {
            let lo = origin + CGFloat(v.rounded(.down)) / scale, hi = lo + 1 / scale
            return lo >= -1e-6 && hi <= side + 1e-6
        }
        return within(x, origin.x, scale.width, windowSize.width) && within(y, origin.y, scale.height, windowSize.height)
    }

    // A point in a pixel inWindow allows, kept just inside the window.
    public func clamped(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), max(0, windowSize.width - 0.5)), y: min(max(p.y, 0), max(0, windowSize.height - 0.5)))
    }

    // Picture pixels per point, across and down, for a picture of `area`. Zero for no area.
    public static func scale(picture: CGSize, covering area: CGSize) -> CGSize {
        guard area.width > 0, area.height > 0 else { return .zero }
        return CGSize(width: picture.width / area.width, height: picture.height / area.height)
    }

    // The pixels of a picture to keep for an element's shot: the element's frame (screen
    // points) from the picture's top-left `origin`, at `scale`, trimmed to the picture.
    // CGImage.cropping trims too, and until 4 Dec 2026 the map was made from the untrimmed
    // rect, so a shot of an element running off the window's top put every later click
    // that far below where the agent aimed. nil when nothing of it is in the picture.
    public static func crop(_ element: CGRect, origin: CGPoint, scale: CGSize, picture: CGSize) -> CGRect? {
        guard [scale.width, scale.height].allSatisfy({ $0 > 0 && $0.isFinite }),
              [element.minX, element.minY, element.width, element.height, origin.x, origin.y].allSatisfy(\.isFinite) else { return nil }
        let r = CGRect(x: (element.minX - origin.x) * scale.width, y: (element.minY - origin.y) * scale.height,
                       width: element.width * scale.width, height: element.height * scale.height).integral
            .intersection(CGRect(origin: .zero, size: picture))
        return r.isNull || r.isEmpty ? nil : r
    }

    // A resize moves everything in the picture, though a move doesn't: points are relative
    // to the window. Within a point, as AX frames can come back fractional.
    public func stale(windowSize now: CGSize) -> Bool {
        abs(now.width - windowSize.width) > 1 || abs(now.height - windowSize.height) > 1
    }
}
