import AppKit
import ApplicationServices
import ComputerCubCore

struct Win {
    let el: AXUIElement
    let app: NSRunningApplication
    let id: CGWindowID
    var pid: pid_t { app.processIdentifier }
    var appName: String { app.localizedName ?? "pid \(pid)" }
    var title: String { el.string(kAXTitleAttribute) ?? "" }
    // Mike's iPhone, mirrored: nothing in Accessibility, and keys go on to the phone.
    var isMirroring: Bool { app.bundleIdentifier == "com.apple.ScreenContinuity" }
    // Another computer's screen (Screen Sharing, VNC and RDP viewers). Like the mirror they
    // pass keys on by key code and ignore the text an event carries, so text sent as key 0
    // arrived on Tinker Desk as "aaaaaaa".
    var isRemoteScreen: Bool { Win.remoteScreens.contains(app.bundleIdentifier ?? "") }
    // The window showing the other computer's picture, rather than one of the viewer's own
    // (its Connect dialog, a sign-in sheet), where keys and Command shortcuts are the Mac's as
    // usual. Those have text fields; the picture's window shows Accessibility only its
    // toolbar buttons. Judged by the window, not by focus, which moves as keys are aimed.
    var isRemoteCanvas: Bool {
        guard isRemoteScreen else { return false }
        let text: Set<String> = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole]
        var level = [el]
        for _ in 0..<4 {
            level = level.flatMap { $0.elements(kAXChildrenAttribute) }
            if level.contains(where: { text.contains($0.string(kAXRoleAttribute) ?? "") }) { return false }
        }
        return true
    }
    // Keys for these go as real keys, held modifiers and all, never as text.
    var sendsKeyCodes: Bool { isMirroring || isRemoteCanvas }
    // Modifiers only reach the other computer while the viewer is the active app.
    var inFront: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
    static let remoteScreens: Set<String> = ["com.apple.ScreenSharing", "com.realvnc.vncviewer", "com.microsoft.rdc.macos",
                                             "com.p5sys.jump.mac.viewer"]
}

// Everything the service remembers between commands: which refs point where, and the
// last snapshot of each window so the next look can be a diff.
final class Desktop {
    static let shared = Desktop()

    private var windowRefs: [CGWindowID: String] = [:]
    private var windowsByRef: [String: (pid: pid_t, id: CGWindowID)] = [:]
    private var elementRefs: [AXKey: String] = [:]
    private var elementsByRef: [String: (el: AXUIElement, window: CGWindowID, pid: pid_t)] = [:]
    private var nextWindow = 1
    // Never reused across restarts: see ElementNumbers.
    private var elementNumbers = ElementNumbers()
    private var webTurnedOn: Set<pid_t> = []
    // Each window's last look, per agent session: see LastLooks.
    private var looks = LastLooks<CGWindowID, pid_t>()
    func lastLook(_ id: CGWindowID, all: Bool = false) -> [String]? { looks.lines(id, session: session, all: all) }
    func saw(_ lines: [String], in id: CGWindowID, all: Bool = false) { looks.saw(lines, in: id, session: session, all: all) }
    // How each window's last shot maps onto it, for clicks at a position in the picture.
    // Per agent session, like looks: another agent's element shot of the same window
    // would put this one's clicks somewhere it never saw.
    private var shots: [CGWindowID: [(session: pid_t?, map: ShotMap)]] = [:]
    func lastShot(_ id: CGWindowID) -> ShotMap? { shots[id]?.last { $0.session == session }?.map }
    func took(_ map: ShotMap?, in id: CGWindowID) {
        var kept = shots[id, default: []].filter { $0.session != session }
        if let map { kept.append((session, map)) }
        shots[id] = Array(kept.suffix(4))
    }
    // Who's running the current command, for the marker on the window it uses.
    var agent: String?
    // Which agent session that is (its process), and who last used each window.
    var session: pid_t?
    private var lastUser: [CGWindowID: (session: pid_t, agent: String?, at: Date)] = [:]

    // Two agents in one window undo each other's work without either seeing why: on 3 Nov
    // one thread's taps on Mike's phone kept landing in Walkies, because another thread's
    // script was relaunching Walkies on the phone every 20 seconds. So say when another
    // session has used this window lately.
    func sharedWith(_ win: Win) -> String? {
        guard let session else { return nil }
        defer { lastUser[win.id] = (session, agent, Date()) }
        guard let last = lastUser[win.id], last.session != session else { return nil }
        let ago = Int(Date().timeIntervalSince(last.at))
        guard ago < 180 else { return nil }
        return "Heads up: another \(last.agent ?? "agent") session (pid \(last.session)) used this window \(ago) s ago. "
            + "It may be changing things under you, so what you see or tap can be its doing. Don't fight it: check with \(userName) or wait until it's done."
    }

    // The service gets restarted under agents' feet (a reinstall pkills it), and a fresh
    // count would hand the same window a new ref: w5, then w3, then w1. CGWindowIDs outlive
    // the service, so window refs are saved and picked up again.
    private static let refsFile = Paths.support.appendingPathComponent("window-refs.json")

    private init() {
        guard let data = try? Data(contentsOf: Self.refsFile),
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let refs = saved["refs"] as? [String: [Int]] else { return }
        nextWindow = saved["next"] as? Int ?? 1
        elementNumbers = ElementNumbers(saved: saved["reservedElements"] as? Int)
        // Only windows still open in the same app, and not from before a reboot: window
        // ids and pids start again then, and a saved w3 could name another app's window
        // that happened to get both numbers.
        // A file from before boots were saved has none: then it's from before this boot
        // if it was last written before it.
        let written = (try? FileManager.default.attributesOfItem(atPath: Self.refsFile.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        guard (saved["boot"] as? Int).map({ $0 == Self.boot }) ?? (written >= Double(Self.boot)) else { return }
        var open: [Int: Int] = [:]
        for w in CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? [] {
            if let id = w[kCGWindowNumber as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? Int { open[id] = pid }
        }
        for (r, v) in refs where v.count == 2 && open[v[1]] == v[0] {
            let id = CGWindowID(v[1])
            windowRefs[id] = r
            windowsByRef[r] = (pid_t(v[0]), id)
        }
    }

    // When the Mac booted, in seconds.
    private static let boot: Int = {
        var tv = timeval(), size = MemoryLayout<timeval>.size
        return sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 ? Int(tv.tv_sec) : 0
    }()

    private func saveRefs() {
        let refs = windowsByRef.mapValues { [Int($0.pid), Int($0.id)] }
        let json: [String: Any] = ["next": nextWindow, "reservedElements": elementNumbers.reserved, "refs": refs, "boot": Self.boot]
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return }
        try? data.write(to: Self.refsFile, options: .atomic)
    }

    // Window refs follow the CGWindowID, which lasts as long as the window does.
    func ref(for win: Win) -> String {
        if let r = windowRefs[win.id] { return r }
        let r = "w\(nextWindow)"
        nextWindow += 1
        windowRefs[win.id] = r
        windowsByRef[r] = (win.pid, win.id)
        saveRefs()
        return r
    }

    // What each ref looked like in the last snapshot of its window ("row \"Keyboard\"").
    var signatures: [CGWindowID: [String: String]] = [:]

    func ref(for el: AXUIElement, in win: Win, signature: String? = nil) -> String {
        let key = AXKey(el: el)
        if let r = elementRefs[key] { return r }
        // SwiftUI (System Settings) hands out new elements for the same control on every
        // look. If one looks exactly like a control that just went away, it keeps that
        // control's ref, so diffs show real changes rather than churn.
        if let signature, let old = signatures[win.id]?[signature], let prev = elementsByRef[old],
           !CFEqual(prev.el, el), !prev.el.isAlive {
            elementRefs.removeValue(forKey: AXKey(el: prev.el))
            elementRefs[key] = old
            elementsByRef[old] = (el, win.id, win.pid)
            return old
        }
        let (n, save) = elementNumbers.mint()
        let r = "e\(n)"
        if save { saveRefs() }
        elementRefs[key] = r
        elementsByRef[r] = (el, win.id, win.pid)
        return r
    }

    func lookup(_ ref: String) throws -> (el: AXUIElement, win: Win) {
        guard let e = elementsByRef[ref] else {
            if let n = Int(ref.dropFirst()), n < elementNumbers.first {
                throw CubError("\(ref) is from before ComputerCub restarted, so it's gone. Take another look with `computercub snap`.")
            }
            throw CubError("No element \(ref). Refs come from `computercub snap`.")
        }
        guard e.el.isAlive else { throw CubError("\(ref) has gone (the app removed it). Take another look with `computercub snap`.") }
        return (e.el, try window(pid: e.pid, id: e.window, ref: ref))
    }

    private func window(pid: pid_t, id: CGWindowID, ref: String) throws -> Win {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            throw CubError("The app that had \(ref) has quit.")
        }
        guard let w = windows(of: app).first(where: { $0.id == id }) else {
            throw CubError("The window that had \(ref) has closed.")
        }
        return try marked(w)
    }

    func apps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
    }

    func windows(of app: NSRunningApplication) -> [Win] {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        // A hung app would otherwise stall every command for the default 6 s.
        AXUIElementSetMessagingTimeout(ax, 1.5)
        // Finder lists the desktop among its windows, as a scroll area.
        return ax.elements(kAXWindowsAttribute)
            .filter { $0.string(kAXRoleAttribute) == kAXWindowRole }
            .map { Win(el: $0, app: app, id: $0.windowID) }
    }

    // The app's other on-screen windows over this one that aren't windows of their own in
    // Accessibility: an open menu (its own window, layer 101), a popover (layer 0, but
    // missing from AXWindows), a sheet. Their elements hang off a control in the window,
    // so neither a window-only screenshot nor a walk that stops at buttons sees them.
    func overlays(of win: Win) -> [(id: CGWindowID, frame: CGRect, layer: Int)] {
        guard let wf = win.el.frame else { return [] }
        let own = Set(windows(of: win.app).map(\.id))
        let near = wf.insetBy(dx: -40, dy: -40)
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.compactMap { w in
            guard (w[kCGWindowOwnerPID as String] as? Int32) == win.pid,
                  let n = w[kCGWindowNumber as String] as? Int, !own.contains(CGWindowID(n)),
                  let layer = w[kCGWindowLayer as String] as? Int, layer >= 0,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let f = CGRect(dictionaryRepresentation: b), f.width > 2, f.height > 2, f.intersects(near)
            else { return nil }
            return (CGWindowID(n), f, layer)
        }
    }

    // Apps with no Dock icon (LSUIElement), which menu bar apps such as Mikey Mouse are.
    func menuBarApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .accessory && !$0.isTerminated }
    }

    // An app's item at the right of the menu bar (its NSStatusItem), to press. On older macOS
    // it's under the app's own AXExtrasMenuBar. On macOS 27 MenuBarAgent draws the menu bar,
    // a window per display with a group per item, and the app's AXExtrasMenuBar is empty: the
    // group holds the app's own button in the copy on the display in use, and the app itself
    // in the others. Only that button takes a press (the group says AXPress is unsupported).
    // nil when it has none, or macOS hides it (System Settings › Menu Bar › Allow in the Menu
    // Bar, off for Mikey Mouse on 2 Dec 2026).
    func menuBarItem(of app: NSRunningApplication) -> AXUIElement? {
        let pid = app.processIdentifier
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, 1.5)
        if let own = ax.element("AXExtrasMenuBar")?.elements(kAXChildrenAttribute).first { return own }
        return menuBarAgentItems().first { $0.inner.pid == pid && $0.inner.string(kAXRoleAttribute) != kAXApplicationRole }?.inner
    }

    private var menuBarAgent: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first
    }

    // Each app's item in MenuBarAgent's menu bars: its group, and the app's element inside
    // (macOS's own items, the clock and Wi-Fi, are MenuBarAgent's and left out).
    private func menuBarAgentItems() -> [(group: AXUIElement, inner: AXUIElement)] {
        guard let agent = menuBarAgent else { return [] }
        let host = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(host, 1.5)
        return host.elements(kAXWindowsAttribute).flatMap { $0.elements(kAXChildrenAttribute) }.compactMap { group in
            guard let inner = group.elements(kAXChildrenAttribute).first(where: { $0.pid != agent.processIdentifier }) else { return nil }
            return (group, inner)
        }
    }

    // Apps with an item in the menu bar, for `computercub apps`. Before MenuBarAgent those
    // items were the apps' own windows at the status level (25).
    func menuBarItemOwners() -> Set<pid_t> {
        guard menuBarAgent == nil else { return Set(menuBarAgentItems().map(\.inner.pid)) }
        return Set((CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { ($0[kCGWindowLayer as String] as? Int) == 25 }.compactMap { $0[kCGWindowOwnerPID as String] as? pid_t })
    }

    // Dock apps first, then menu bar apps: see AppMatch.
    func findApp(_ query: String) throws -> NSRunningApplication {
        let all = apps() + menuBarApps()
        let candidates = all.map {
            AppCandidate(name: $0.localizedName ?? "", bundleID: $0.bundleIdentifier,
                         executable: $0.executableURL?.lastPathComponent, inDock: $0.activationPolicy == .regular)
        }
        switch AppMatch.pick(query, in: candidates) {
        case .one(let i): return all[i]
        case .several(let hits):
            throw CubError("\"\(query)\" could be \(hits.compactMap { all[$0].localizedName }.joined(separator: " or ")). Say which.")
        case .none:
            throw CubError("No app like \"\(query)\" is running. Running: \(apps().compactMap(\.localizedName).joined(separator: ", "))")
        }
    }

    // The window with that id, if it has a ref and is still open.
    func window(id: CGWindowID) -> Win? { windowRefs[id].flatMap { try? window($0) } }

    // A window can be named as w3, an element ref (its window), an app ("Finder"), an app
    // and part of a title ("Chrome:Web Store"), or "front" for whatever Mike is looking at.
    func window(_ target: String) throws -> Win {
        if Ref.isWindow(target) {
            guard let w = windowsByRef[target] else { throw CubError("No window \(target). `computercub windows` lists them.") }
            return try window(pid: w.pid, id: w.id, ref: target)
        }
        if Ref.isElement(target) { return try lookup(target).win }

        var appQuery = target, titleQuery = ""
        if let i = target.firstIndex(of: ":") {
            appQuery = String(target[..<i])
            titleQuery = target[target.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        let app: NSRunningApplication
        if appQuery == "front" {
            guard let f = NSWorkspace.shared.frontmostApplication else { throw CubError("Nothing is frontmost.") }
            app = f
        } else {
            app = try findApp(appQuery)
        }
        let wins = windows(of: app)
        let name = app.localizedName ?? appQuery
        guard !wins.isEmpty else {
            if app.activationPolicy == .regular { throw CubError("\(name) has no windows open (on this Space).") }
            throw CubError("\(name) has no windows open. It's a menu bar app: `computercub menu \"\(name)\"` lists its menu, and picks from it.")
        }
        if !titleQuery.isEmpty {
            let matches = wins.filter { $0.title.localizedCaseInsensitiveContains(titleQuery) }
            guard !matches.isEmpty else {
                throw CubError("No \(name) window titled like \"\(titleQuery)\". Its windows: \(wins.map { "\"\(clip($0.title, 60))\"" }.joined(separator: ", "))")
            }
            return try marked(preferFocused(matches, app))
        }
        return try marked(preferFocused(wins, app))
    }

    // The window of this very app that keys and menus go to, as `window(_:)` picks it for
    // an app name: menu has the app already, and a name can be shared or hold a colon.
    func window(of app: NSRunningApplication) throws -> Win {
        let wins = windows(of: app)
        guard !wins.isEmpty else { throw CubError("\(app.localizedName ?? "That app") has no windows open (on this Space).") }
        return try marked(preferFocused(wins, app))
    }

    // Every command that uses a window comes through here, so this is where the window
    // gets its "agent at work" mark, and where a stop from Mike is enforced.
    private func marked(_ w: Win) throws -> Win {
        try Marks.shared.use(w.id, agent: agent)
        return w
    }

    private func preferFocused(_ wins: [Win], _ app: NSRunningApplication) -> Win {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let f = ax.element(attr), let w = wins.first(where: { CFEqual($0.el, f) }) { return w }
        }
        return wins[0]
    }

    // Which app owns a drop target, so a drag between apps isn't mistaken for
    // something covering it.
    func windowOwner(_ target: String) -> pid_t? {
        if Ref.isElement(target) { return elementsByRef[target]?.pid }
        return try? window(target).pid
    }

    func header(_ win: Win) -> String {
        "\(ref(for: win)) \(win.appName) \"\(clip(win.title))\""
    }

    func describe(_ win: Win, focused: AXUIElement?) -> String {
        var s = "\(ref(for: win)) \"\(clip(win.title, 70))\""
        let v = win.el.values([kAXSubroleAttribute, kAXMinimizedAttribute])
        if let f = win.el.frame {
            s += " \(Int(f.width))×\(Int(f.height)) on \(Self.display(for: f))"
        }
        var flags: [String] = []
        if let focused, CFEqual(focused, win.el) { flags.append("focused") }
        if (v[kAXMinimizedAttribute] as? Bool) == true { flags.append("minimised") }
        if let sub = v[kAXSubroleAttribute] as? String, sub != "AXStandardWindow" {
            flags.append(sub.replacingOccurrences(of: "AX", with: "").lowercased())
        }
        if !flags.isEmpty { s += " [\(flags.joined(separator: ", "))]" }
        return s
    }

    // NSScreen frames are bottom-left origin; AX frames are top-left from the main
    // display. Flip using the main display's height so they line up on every display.
    static func display(for frame: CGRect) -> String {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return "?" }
        let c = CGPoint(x: frame.midX, y: frame.midY)
        for s in screens {
            let f = s.frame
            let topLeft = CGRect(x: f.minX, y: primary.frame.height - f.maxY, width: f.width, height: f.height)
            if topLeft.contains(c) { return s.localizedName }
        }
        return "no display (off-screen)"
    }

    // Chromium and Electron only build their web accessibility tree when they think a
    // screen reader is listening. AXManualAccessibility asks for it without the window
    // animation side effects of AXEnhancedUserInterface. Returns true the first time.
    func ensureWeb(_ app: NSRunningApplication) -> Bool {
        let pid = app.processIdentifier
        if enhanced[pid] != nil { enhanced[pid] = Date() }
        guard !webTurnedOn.contains(pid) else { return false }
        webTurnedOn.insert(pid)
        return AXUIElementCreateApplication(pid).set("AXManualAccessibility", kCFBooleanTrue) == .success
    }

    // Chrome itself (as opposed to Electron) may only listen to AXEnhancedUserInterface,
    // the switch VoiceOver flips. It makes Chrome keep a full tree for every tab and
    // slows its window animations, so relaxWeb hands it back once we stop looking.
    private var enhanced: [pid_t: Date] = [:]

    func tryEnhancedWeb(_ app: NSRunningApplication) -> Bool {
        let pid = app.processIdentifier
        guard enhanced[pid] == nil else { return false }
        guard AXUIElementCreateApplication(pid).set("AXEnhancedUserInterface", kCFBooleanTrue) == .success else { return false }
        enhanced[pid] = Date()
        return true
    }

    func relaxWeb(idleFor seconds: TimeInterval) {
        for (pid, used) in enhanced where Date().timeIntervalSince(used) > seconds {
            AXUIElementCreateApplication(pid).set("AXEnhancedUserInterface", kCFBooleanFalse)
            enhanced.removeValue(forKey: pid)
        }
    }

    static func isChromium(_ app: NSRunningApplication) -> Bool {
        let id = app.bundleIdentifier?.lowercased() ?? ""
        return ["chrome", "chromium", "brave", "edgemac", "thebrowser", "helium", "vivaldi", "opera"].contains { id.contains($0) }
    }
}
