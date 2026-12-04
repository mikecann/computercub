import AppKit
import ComputerCubCore
import ScreenCaptureKit
import UniformTypeIdentifiers

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    // COMPUTERCUB_HOME lets a dev build serve beside the installed app, with its own socket
    // and saved refs, so testing a change doesn't stop ComputerCub for every other agent.
    static let support = ProcessInfo.processInfo.environment["COMPUTERCUB_HOME"].map { URL(fileURLWithPath: $0) }
        ?? home.appendingPathComponent("Library/Application Support/ComputerCub")
    static let policy = ServicePolicy(environment: ProcessInfo.processInfo.environment)
    static let isDev = policy.isPrivate
    static let socket = support.appendingPathComponent("computercub.sock").path
    static let cache = home.appendingPathComponent("Library/Caches/ComputerCub")
    static let shots = cache.appendingPathComponent("shots")
    static let reads = cache.appendingPathComponent("reads")
}

// Window-only screenshots. Never the whole screen: ScreenCaptureKit's single-window
// filter captures just that window, even when it's behind others.
enum Shot {
    // overlays: the window's open menus and popovers (Desktop.overlays), which are windows
    // of their own and so would be left out of a single-window capture.
    // Also returns how the picture maps onto the window, for `click <window> x y`.
    static func capture(_ win: Win, crop: CGRect?, maxSide: Int, overlays: [(id: CGWindowID, frame: CGRect, layer: Int)] = []) throws -> (line: String, map: ShotMap?) {
        guard CGPreflightScreenCaptureAccess() else {
            if Paths.policy.allowsSetup { CGRequestScreenCaptureAccess() }
            if Paths.isDev {
                // Older clients also understand this refusal without trying to restart us.
                throw CubError("Private service is missing Screen Recording access. Stop and report it to the owning host.")
            }
            throw CubError("ComputerCub needs Screen Recording for screenshots: System Settings › Privacy & Security › Screen & System Audio Recording, turn on ComputerCub. Everything else works without it. Once it's on, the next shot restarts ComputerCub to pick it up (at most once a minute).", restart: mayRestartForGrant())
        }
        guard win.id != 0 else { throw CubError("Can't find that window's id, so can't capture it.") }

        final class Box: @unchecked Sendable {
            var image: CGImage?
            var error: Error?
            var composited: CGRect?  // the bit of screen shot, when it's the window and its menus
        }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        let id = win.id
        let shrink = crop == nil
        let maxSide = maxSide > 0 ? maxSide : 1600  // 0 or less made an empty capture
        // One read of the window's frame for the whole shot; the area and map come from it.
        // With none, there's no map, and no menus either, as they're found around it.
        let frame = win.el.frame ?? .null
        let extra = frame.isNull ? [] : Set(overlays.map(\.id))
        let area = overlays.reduce(frame) { $0.union($1.frame) }
        // Which of them are in front of the window, from the window list (front to back),
        // read with them rather than after the capture, when one could have closed and
        // dropped out though the picture still shows it.
        let order = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
            .compactMap { $0[kCGWindowNumber as String] as? Int }.map(CGWindowID.init)
        let mine = order.firstIndex(of: win.id) ?? order.count
        Task.detached {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard let w = content.windows.first(where: { $0.windowID == id }) else {
                    throw CubError("ScreenCaptureKit can't see that window (minimised?).")
                }
                let filter: SCContentFilter
                let cfg = SCStreamConfiguration()
                let display = content.displays.first(where: { $0.frame.contains(CGPoint(x: w.frame.midX, y: w.frame.midY)) })
                if !extra.isEmpty, let display {
                    // Just these windows, composited as they are on screen, nothing else's.
                    let these = content.windows.filter { $0.windowID == id || extra.contains($0.windowID) }
                    filter = SCContentFilter(display: display, including: these)
                    // Only what's on that display: the rest of a window across two isn't shot.
                    let shown = area.intersection(display.frame)
                    cfg.sourceRect = shown.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
                    cfg.ignoreShadowsDisplay = true
                    box.composited = shown
                } else {
                    filter = SCContentFilter(desktopIndependentWindow: w)
                }
                let scale = CGFloat(filter.pointPixelScale)
                let rect = box.composited ?? filter.contentRect
                var size = CGSize(width: rect.width * scale, height: rect.height * scale)
                let long = max(size.width, size.height)
                // Big captures cost tokens for nothing; 1600 px is plenty to read a window.
                if shrink, long > CGFloat(maxSide) {
                    size = CGSize(width: size.width * CGFloat(maxSide) / long, height: size.height * CGFloat(maxSide) / long)
                }
                cfg.width = Swift.max(1, Int(size.width.rounded()))
                cfg.height = Swift.max(1, Int(size.height.rounded()))
                // Stretch to exactly this size each way, as ShotMap assumes, rather than
                // keep the aspect ratio and pad: the sides were rounded on their own.
                cfg.preservesAspectRatio = false
                cfg.showsCursor = false
                cfg.ignoreShadowsSingleWindow = true
                box.image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            } catch {
                box.error = error
            }
            done.signal()
        }
        if done.wait(timeout: .now() + 15) == .timedOut { throw CubError("The screenshot timed out.") }
        if let e = box.error { throw e }
        guard var image = box.image else { throw CubError("The screenshot came back empty.") }

        // A window that resized meanwhile makes the picture's spots wrong. So does one that
        // moved, for a composited shot: that's of the screen where the window was.
        if !frame.isNull, box.composited != nil ? win.el.frame != frame : win.el.frame?.size != frame.size {
            throw CubError("The window moved or resized while the shot was taken. Take it again.")
        }
        // The picture's top-left on screen, and pixels per point each way.
        let covered = box.composited ?? frame
        let picture = CGSize(width: image.width, height: image.height)
        let s = ShotMap.scale(picture: picture, covering: covered.size)
        var corner = covered.isNull ? .zero : covered.origin
        if let crop {
            // Not the whole window instead: that's not what was asked for, and may show
            // things the agent had no business seeing.
            guard s.width > 0, let r = ShotMap.crop(crop, origin: corner, scale: s, picture: picture), let c = image.cropping(to: r) else {
                throw CubError("None of that element is in view to shoot. Scroll it into view, or shoot the whole window.")
            }
            image = c
            corner = CGPoint(x: corner.x + r.minX / s.width, y: corner.y + r.minY / s.height)
        }
        // What the picture shows in front of the window (its popovers and menus, on any
        // layer), which a click mustn't go through: it'd reach the window, not them.
        let floating = box.composited == nil ? [] : overlays.filter { o in order.firstIndex(of: o.id).map { $0 < mine } ?? false }
            .map { $0.frame.offsetBy(dx: -frame.minX, dy: -frame.minY) }
        let map = s.width > 0 ? ShotMap(origin: CGPoint(x: corner.x - frame.minX, y: corner.y - frame.minY), scale: s,
                                        size: CGSize(width: image.width, height: image.height), windowSize: frame.size, covered: floating) : nil

        sweep()
        try FileManager.default.createDirectory(at: Paths.shots, withIntermediateDirectories: true)
        let url = Paths.shots.appendingPathComponent("\(safeName(win.appName))-\(stamp()).png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CubError("Couldn't write \(url.path).")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CubError("Couldn't write \(url.path).") }
        let open = overlays.contains { $0.layer >= 101 } ? "an open menu" : "what's open over it"
        return ("\(url.path) (\(image.width)×\(image.height))" + (box.composited != nil ? ", with \(open)" : ""), map)
    }

    // Whether a shot without Screen Recording may ask for a restart to pick it up: see
    // ScreenGrant. When it last asked is on disk, since the restart is what it asks for.
    private static let grantAsked = Paths.support.appendingPathComponent("screen-restart-asked")

    private static func mayRestartForGrant(now: Date = Date()) -> Bool {
        let last = (try? String(contentsOf: grantAsked, encoding: .utf8)).flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0) }
        // A minute, not more: the first ask comes before the grant (that's how agents find it's
        // off), so a longer wait kept the restart from the shot after Mike turned it on.
        guard ScreenGrant.shouldRestart(lastAsked: last, now: now, window: 60) else { return false }
        try? String(now.timeIntervalSince1970).write(to: grantAsked, atomically: true, encoding: .utf8)
        return true
    }

    // A tiny greyscale picture of the window, kept in memory only, for telling whether a
    // scroll did anything in a window Accessibility can't see into. Nil without Screen
    // Recording or when the capture fails.
    static func thumb(_ win: Win, width: Int = 64) -> [UInt8]? {
        guard CGPreflightScreenCaptureAccess(), win.id != 0 else { return nil }
        final class Box: @unchecked Sendable { var image: CGImage? }
        let box = Box(), done = DispatchSemaphore(value: 0), id = win.id
        Task.detached {
            if let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
               let w = content.windows.first(where: { $0.windowID == id }) {
                let cfg = SCStreamConfiguration()
                cfg.width = width
                cfg.height = max(1, Int(Double(width) * w.frame.height / max(w.frame.width, 1)))
                // Stretch to exactly this size each way, as ShotMap assumes, rather than
                // keep the aspect ratio and pad: the sides were rounded on their own.
                cfg.preservesAspectRatio = false
                cfg.showsCursor = false
                cfg.ignoreShadowsSingleWindow = true
                box.image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg)
            }
            done.signal()
        }
        guard done.wait(timeout: .now() + 5) == .success, let image = box.image else { return nil }
        var px = [UInt8](repeating: 0, count: image.width * image.height)
        let drew = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return drew ? px : nil
    }

    // Screenshots and long reads can hold anything that was on screen, so they don't
    // hang around: an hour, or `computercub clean` for right now.
    static func sweep(olderThan age: TimeInterval = 3600) {
        let fm = FileManager.default
        for dir in [Paths.shots, Paths.reads] {
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
                let url = dir.appendingPathComponent(name)
                let modified = (try? fm.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
                if Date().timeIntervalSince(modified) >= age { try? fm.removeItem(at: url) }
            }
        }
    }

    static func safeName(_ s: String) -> String {
        String(s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" })
    }

    private static let stamper: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HHmmss-SSS"
        return f
    }()
    static func stamp() -> String { stamper.string(from: Date()) }
}
