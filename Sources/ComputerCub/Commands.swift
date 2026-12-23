import AppKit
import ApplicationServices
import ComputerCubCore

typealias Reply = ClientReply
typealias Args = CommandArguments

extension CommandArguments {
    func at(_ i: Int, _ what: String) throws -> String {
        guard i < pos.count else { throw CubError("Missing \(what). See `computercub help`.") }
        return pos[i]
    }
}

let helpText = """
ComputerCub: computer use for your Mac. Agents use its apps through the Accessibility API.

  computercub apps                            running apps, and the menu bar ones
  computercub windows [app]                   windows, with refs (w3), size and display
  computercub snap <window> [--full] [--all]  what you can click or type in, with refs
                                              (e12); after the first look, only what changed
  computercub snap <window> --find <text>     just the controls whose line has that text,
                                              searching the whole window, links with
                                              their full address (→ https://…)
  computercub read <window|ref>               the words in a window or element; a ref
                                              also lists its links' addresses
  computercub click <ref> [--double] [--right] [--mouse] [--pointer]
                                              --mouse sends a click to the window, pointer
                                              untouched; --pointer uses the real one and
                                              leaves the window in front. --right opens a
                                              right-click menu, pointer untouched
  computercub click <window> <x> <y> [--double] [--right] [--pointer]
                                              for windows with no refs: a spot in the window's
                                              last shot, in that picture's pixels
  computercub swipe <window> <x> <y> <x2> <y2> [--pointer]
                                              press, drag and let go, same pixels. Pages a phone's
                                              home screen; lists need scroll
  computercub type <window> <text> [--submit] [--front]
                                              for windows with no refs: keys for whatever's
                                              focused, so click the field first
  computercub type <ref> <text> [--submit] [--keys] [--front]
                                              replaces the field's text; passwords are refused.
                                              Alone it just sets the value; --submit and --keys
                                              use real keys, for when the app has to notice.
                                              If keys can't reach it, --front brings it up
  computercub press <window|ref> <keys>... [--front]
                                              e.g. cmd+shift+g, return, escape, tab, down. The
                                              window stays in the background: cmd shortcuts
                                              press their menu item. Where keys can't reach it,
                                              it says so; --front brings it forward.
                                              Quote keys with [ or ]: 'cmd+[' (zsh globs them).
                                              ? is shift+/, * is shift+8
  computercub menu <app> [File > New Window] [--extra]
                                              list an app's menus, or pick an item. For a
                                              menu bar app (no Dock icon) it's the menu under
                                              its item in the menu bar, opened, read or picked
                                              and closed in one go. --extra does that for a
                                              Dock app's item
  computercub scroll <ref|window> [up|down] [--front]
                                              bring an element into view, or page a scroll area.
                                              With no scroll area (GPUI apps), wheel scrolls
                                              sent to the window, pointer untouched. In a window
                                              with no refs (iPhone Mirroring), flicks from the
                                              background, about 40% a go; the real pointer only
                                              if they miss and \(userName)'s been away 2 min.
                                              Screen Sharing: [up|down] [x y] over that spot,
                                              with the real pointer (--front while he's here)
  computercub drag <ref> <ref|window>         a real mouse drag, e.g. a file onto a folder
  computercub move <window> <x> <y> [w h]     move (and resize) a window, in points from the
                                              main display's top-left corner
  computercub shot <window|ref> [--max 1600]  window-only PNG; prints the path and size,
                                              deleted after an hour. --max is for whole windows
  computercub handoff <window> <message> [--wait 300]
                                              brings the window up with an "Over to you" panel,
                                              for sign-ins, passkeys and anything else that only
                                              the person at the Mac should do
  computercub resume                          after \(userName) clicks stop on a window's
                                              marker: lifts every stop, on all windows; only
                                              when they say so. A stop lapses after 30 min
  computercub phone [status|stop]             \(userName)'s iPhone through its own helper (needs it
                                              unlocked); shot, click, swipe, scroll, type and
                                              press take `phone` as the window. --long on click
                                              holds; press takes home, return, delete, tab
  computercub doctor                          permissions and displays
  computercub setup                           the window that walks through the permissions
  computercub clean [--all]                   delete your screenshots and saved reads now;
                                              --all takes other sessions' too
  computercub quit                            stop the background app
  computercub --local <command>              explicitly run in this process (development)

A window is w3, an app ("Finder"), an app and part of its title ("Chrome:Web Store"),
or "front". Menu bar apps also go by their program's name ("mikey-mouse"). Clicks,
typing and keys answer with what changed, so there's no need to snap again after each one.
Use -- before literal text beginning with --, for example: computercub type w3 -- --submit.
"""

final class Commands {
    static let shared = Commands()
    let desk = Desktop.shared
    private let work = DispatchQueue(label: "computercub.work")

    func run(_ argv: [String], agent: String? = nil, session: pid_t? = nil) -> Reply {
        guard let cmd = argv.first else { return Reply(ok: true, out: helpText) }
        let a = Args(Array(argv.dropFirst()))
        do {
            switch cmd {
            case "help", "-h", "--help": return Reply(ok: true, out: helpText)
            // Waits for Mike outside the work queue, so other commands still run meanwhile.
            case "handoff": return Reply(ok: true, out: try handoff(a, agent: agent, session: session))
            case "setup":
                guard Paths.policy.allowsSetup else { throw CubError("Private service setup belongs to its owning host. Stop if required OS permissions are missing.") }
                guard !Thread.isMainThread else { throw CubError("setup needs the ComputerCub app; run the installed `computercub`.") }
                DispatchQueue.main.async { SetupWindowController.shared.show() }
                return Reply(ok: true, out: "Opened ComputerCub's setup window.")
            case "quit":
                // Hand Chrome back its normal accessibility mode before going, and stop the
                // phone helper: a child process outlives us, and the next run only adopts it,
                // so nothing would ever stop it.
                work.sync { desk.relaxWeb(idleFor: 0); _ = Phone.shared.stop() }
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { exit(0) }
                return Reply(ok: true, out: "ComputerCub stopped.")
            case "resume":
                let n = Marks.shared.resume()
                return Reply(ok: true, out: n == 0 ? "Nothing was stopped." : "Lifted \(userName)'s stop on \(n == 1 ? "1 window" : "\(n) windows").")
            default:
                return Reply(ok: true, out: try work.sync {
                    desk.agent = agent
                    desk.session = session
                    return try dispatch(cmd, a)
                })
            }
        } catch let e as CubError {
            return Reply(ok: false, out: e.description, restart: e.restart)
        } catch {
            return Reply(ok: false, out: "\(error)")
        }
    }

    // Called from the service's timer.
    func tick() {
        work.async { self.desk.relaxWeb(idleFor: 120); Phone.shared.tick() }
    }

    private func dispatch(_ cmd: String, _ a: Args) throws -> String {
        // The phone through its own helper, which needs nothing from the Mac's screen, so
        // before the Accessibility and screen-lock checks.
        if cmd == "phone" || (["shot", "click", "swipe", "scroll", "type", "press", "snap", "read"].contains(cmd) && a.pos.first?.lowercased() == "phone") {
            return try Phone.shared.run(cmd, a)
        }
        if cmd == "doctor" { return doctor() }
        if cmd == "clean" {
            let (deleted, left) = Captures.clean([Paths.shots, Paths.reads], session: desk.session, all: a.has("all"))
            return "Deleted \(deleted) screenshots and saved reads, \(a.has("all") ? "everyone's" : "all yours")."
                + (left == 0 ? "" : " Left \(left) that other sessions may be using; they go within the hour.")
        }
        guard AXIsProcessTrusted() else {
            throw CubError("ComputerCub doesn't have Accessibility yet. System Settings › Privacy & Security › Accessibility, turn on ComputerCub, then try again.")
        }
        // Without this they'd all report the windows as closed, and keys meant for a window
        // could end up on the lock screen. apps and menu don't need windows.
        if !["apps", "menu"].contains(cmd), screenLocked { throw CubError(ScreenLock.refusal(user: userName)) }
        // On the phone, --pointer and --front take Mike's mouse and keyboard while iPhone
        // Mirroring comes forward, and agents reached for them after one missed tap and kept
        // going for ten minutes while he was typing. So the mirror refuses them while he's at
        // the Mac; the plain commands all work from the background.
        if a.has("pointer") || a.has("front"), let t = a.pos.first, let win = try? desk.window(t), win.isMirroring {
            try mayBorrow(win, a.has("pointer") ? "--pointer" : "--front")
        }
        switch cmd {
        case "apps": return apps()
        case "windows": return try windows(a.pos.first)
        case "snap":
            if let text = a.flags["find"] { return try find(try a.at(0, "a window"), text) }
            return try snap(try a.at(0, "a window"), full: a.has("full"), all: a.has("all"))
        case "read": return try read(try a.at(0, "a window or ref"))
        case "click":
            let right = a.has("right")
            if right && (a.has("double") || a.has("pointer")) { throw CubError("--right is a single click sent to the window, so leave out --double and --pointer.") }
            if a.pos.count > 1 { return try click(try a.at(0, "a window"), Array(a.pos.dropFirst()), double: a.has("double"), right: right, pointer: a.has("pointer")) }
            return try click(try a.at(0, "a ref"), mouse: a.has("mouse"), double: a.has("double"), right: right, pointer: a.has("pointer"))
        case "swipe": return try swipe(try a.at(0, "a window"), Array(a.pos.dropFirst()), pointer: a.has("pointer"))
        case "type":
            let target = try a.at(0, "a ref or window")
            if !Ref.isElement(target) {
                return try type(window: target, try a.at(1, "the text"), submit: a.has("submit"), front: a.has("front"))
            }
            return try type(target, try a.at(1, "the text"), submit: a.has("submit"), keys: a.has("keys"), front: a.has("front"))
        case "press": return try press(try a.at(0, "a window or ref"), Array(a.pos.dropFirst()), front: a.has("front"))
        case "menu": return try menu(try a.at(0, "an app"), a.pos.count > 1 ? a.pos[1] : nil, extra: a.has("extra"))
        case "scroll": return try scroll(try a.at(0, "a ref or window"), a.pos.count > 1 ? a.pos[1] : nil, at: Array(a.pos.dropFirst(2)), front: a.has("front"))
        case "shot": return try shot(try a.at(0, "a window or ref"), max: Int(a.flags["max"] ?? "") ?? 1600)
        case "drag": return try drag(try a.at(0, "what to drag"), try a.at(1, "where to drop it"))
        case "move": return try move(try a.at(0, "a window"), Array(a.pos.dropFirst()))
        default: throw CubError("No command \"\(cmd)\". See `computercub help`.")
        }
    }

    // MARK: Looking

    private var screenLocked: Bool {
        ScreenLock.isLocked(session: CGSessionCopyCurrentDictionary() as? [String: Any])
    }

    private func doctor() -> String {
        var out = [
            "Accessibility: " + (AXIsProcessTrusted() ? "on" : "off. System Settings › Privacy & Security › Accessibility, turn on ComputerCub"),
            "Screen Recording: " + (CGPreflightScreenCaptureAccess() ? "on" : "off, needed for `computercub shot`, clicks at a position in a window with no refs, and checking a scroll landed. System Settings › Privacy & Security › Screen & System Audio Recording, turn on ComputerCub"),
            "Screen: " + (screenLocked ? "locked, so no windows can be seen or used until \(userName) unlocks" : "unlocked"),
            "Running from: \(Bundle.main.bundlePath) (pid \(getpid()))",
            "Displays:",
        ]
        for (i, s) in NSScreen.screens.enumerated() {
            let f = s.frame
            out.append("  \(s.localizedName) \(Int(f.width))×\(Int(f.height)) @\(Int(s.backingScaleFactor))x\(i == 0 ? " (main)" : "")")
        }
        return out.joined(separator: "\n")
    }

    private func apps() -> String {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let locked = screenLocked
        let list = desk.apps().map { app in
            var s = app.localizedName ?? "pid \(app.processIdentifier)"
            if app.processIdentifier == front { s += " [frontmost]" }
            if app.isHidden { s += " [hidden]" }
            // Every app would say 0 windows while locked, which isn't true.
            if locked { return s }
            let n = desk.windows(of: app).count
            return s + (n == 1 ? ", 1 window" : ", \(n) windows")
        }.joined(separator: "\n")
        // Menu bar apps have no Dock icon; their menus open from `menu`.
        let owners = desk.menuBarItemOwners()
        let bar = desk.menuBarApps().filter { owners.contains($0.processIdentifier) }.compactMap(\.localizedName)
        let extras = bar.isEmpty ? "" : "\nIn the menu bar only: " + bar.joined(separator: ", ")
        return (locked ? "The screen is locked, so window counts aren't available.\n\(list)" : list) + extras
    }

    private func windows(_ query: String?) throws -> String {
        let list = try query.map { [try desk.findApp($0)] } ?? desk.apps()
        var out: [String] = []
        for app in list {
            let wins = desk.windows(of: app)
            if wins.isEmpty && query == nil { continue }
            out.append(app.localizedName ?? "pid \(app.processIdentifier)")
            let focused = AXUIElementCreateApplication(app.processIdentifier).element(kAXFocusedWindowAttribute)
            for w in wins { out.append("  " + desk.describe(w, focused: focused)) }
            if wins.isEmpty {
                out.append(app.activationPolicy == .regular ? "  (no windows on this Space)"
                    : "  (no windows: a menu bar app, so `computercub menu \"\(app.localizedName ?? "")\"` opens its menu)")
            }
        }
        return out.joined(separator: "\n")
    }

    private func snap(_ target: String, full: Bool, all: Bool) throws -> String {
        let win = try desk.window(target)
        let lines = Snapshot.lines(win, desk, all: all)
        let before = desk.lastLook(win.id, all: all)
        desk.saw(lines, in: win.id, all: all)
        let d = SnapDiff.diff(full ? nil : before, lines)
        return desk.header(win) + (d.full ? "" : " (changes since the last look)") + "\n" + d.text
    }

    // Long settings panes put the control you want hundreds of lines down. This walks
    // everything (as --all) but prints only the matches, and leaves the last look alone
    // so the next snap still diffs against what the agent last saw in full.
    private func find(_ target: String, _ text: String) throws -> String {
        guard !text.isEmpty else { throw CubError("Find what? e.g. `computercub snap \(target) --find Privacy`.") }
        let win = try desk.window(target)
        let lines = Snapshot.lines(win, desk, all: true, fullURLs: true)
        // Landmarks ([sheet], [toolbar]) say where a match is; keep the one above each.
        var out: [String] = [], landmark: String?
        for l in lines {
            let hit = l.localizedCaseInsensitiveContains(text)
            if l.hasPrefix("[") {
                landmark = hit ? nil : l
                if hit { out.append(l) }
                continue
            }
            guard hit else { continue }
            if let m = landmark { out.append(m); landmark = nil }
            out.append(l)
        }
        let header = desk.header(win)
        if out.isEmpty { return "\(header)\nNothing matching \"\(text)\" in its \(lines.count) lines. `computercub read \(desk.ref(for: win))` has the words that aren't controls." }
        return "\(header) (matching \"\(text)\")\n" + out.joined(separator: "\n")
    }

    private func read(_ target: String) throws -> String {
        let root: AXUIElement, win: Win
        let isRef = Ref.isElement(target)
        if isRef {
            (root, win) = try desk.lookup(target)
        } else {
            win = try desk.window(target)
            root = win.el
            _ = desk.ensureWeb(win.app)
        }
        var out: [String] = []
        // Reading one element (a chat message) also lists the addresses of its links,
        // which the words alone don't carry. A whole window would be too many.
        var links: [String] = []
        let wantLinks = isRef
        var visited = 0
        func walk(_ el: AXUIElement, _ depth: Int) {
            visited += 1
            guard visited < 12000, depth < 120 else { return }
            let v = el.values([kAXRoleAttribute, kAXSubroleAttribute, kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXChildrenAttribute])
            let role = v[kAXRoleAttribute] as? String ?? ""
            var text: String?
            switch role {
            case "AXStaticText": text = v[kAXValueAttribute] as? String
            case "AXHeading":
                if let t = (v[kAXTitleAttribute] as? String) ?? (v[kAXDescriptionAttribute] as? String), !t.isEmpty {
                    out.append("## \(t)")
                    return
                }
            case "AXTextField", "AXTextArea":
                if (v[kAXSubroleAttribute] as? String) != "AXSecureTextField" { text = v[kAXValueAttribute] as? String }
            case "AXSecureTextField", "AXColumn", "AXScrollBar": return
            case "AXLink" where wantLinks:
                if let url = Snapshot.url(of: el), !links.contains(where: { $0.hasSuffix(url) }) {
                    let t = clip((v[kAXTitleAttribute] as? String) ?? (v[kAXDescriptionAttribute] as? String) ?? "", 60)
                    links.append(t.isEmpty ? url : "\(t) → \(url)")
                }
            default: break
            }
            if let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, out.last != t { out.append(t) }
            for k in v[kAXChildrenAttribute] as? [AXUIElement] ?? [] { walk(k, depth + 1) }
        }
        walk(root, 0)
        if !links.isEmpty { out += ["## Links"] + links }
        let text = out.joined(separator: "\n")
        let header = desk.header(win)
        // Long pages go to a file, so the agent can grep them instead of reading it all.
        if text.count > 6000 {
            Shot.sweep()
            try FileManager.default.createDirectory(at: Paths.reads, withIntermediateDirectories: true)
            let url = Paths.reads.appendingPathComponent("\(Shot.safeName(win.appName))-\(Shot.stamp()).txt")
            try text.write(to: url, atomically: true, encoding: .utf8)
            Captures.own(url, session: desk.session)
            // The links are what a ref read is often for, so they make the cut either way.
            let tail = links.isEmpty ? "" : "\n## Links\n" + links.joined(separator: "\n")
            return "\(header)\n\(text.prefix(1500))\n… \(text.count) characters in all, saved to \(url.path) (deleted after an hour)\(tail)"
        }
        return "\(header)\n\(text)"
    }

    // MARK: Doing

    // Runs an action, waits for the window to settle, and answers with what changed,
    // plus any new windows the app opened (a Save sheet, a Go to Folder box).
    // settle: look again until two looks agree, for things that animate. Each look of a
    // long pane can take seconds on a busy Mac, so scrolls (which rarely change the
    // list) take just one.
    private func mayBorrow(_ win: Win, _ flag: String) throws {
        guard Input.mikeActive() else { return }
        throw CubError("Not done: \(flag) on iPhone Mirroring takes \(userName)'s mouse and keyboard, and he's used the Mac in the last two minutes. "
            + "Run it again without \(flag): clicks, swipes, typing and keys all reach the phone from the background. The first one after it connects "
            + "often gets eaten, so if a shot shows a miss, send it again the same way. If it really can't be done from the background, wait until "
            + "he's been away a couple of minutes, or ask him. Don't get round this with osascript or your own events: they take his input just the same.")
    }

    private func acting(_ win: Win, settle: Bool = true, _ body: () throws -> String) throws -> String {
        let before = Set(desk.windows(of: win.app).map(\.id))
        let earlier = sheetElsewhere(win)
        let shared = desk.sharedWith(win)
        var out: [String]
        do { out = [try body()] } catch let e as CubError where shared != nil {
            // Refused or failed: the warning that another agent is on this window still matters.
            throw CubError(e.description + "\n" + shared!, restart: e.restart)
        }
        usleep(250_000)
        if win.el.isAlive {
            var lines = Snapshot.lines(win, desk)
            for _ in 0..<(settle ? 3 : 0) {
                usleep(250_000)
                guard win.el.isAlive else { break }
                let again = Snapshot.lines(win, desk)
                if again == lines { break }
                lines = again
            }
            let d = SnapDiff.diff(desk.lastLook(win.id), lines)
            desk.saw(lines, in: win.id)
            // "(no change)" would read as the action having missed in a window like iPhone
            // Mirroring, which can't say what changed.
            if lines.isEmpty {
                out.append("This window shows nothing to Accessibility, so a new `computercub shot \(desk.ref(for: win))` is the way to see what it did.")
            } else {
                out.append(desk.header(win) + (d.full ? "" : " (changes)") + "\n" + d.text)
            }
        } else {
            out.append("\(desk.ref(for: win)) closed.")
        }
        for w in desk.windows(of: win.app) where w.id != 0 && !before.contains(w.id) {
            let lines = Snapshot.lines(w, desk)
            desk.saw(lines, in: w.id)
            out.append("New window: \(desk.header(w))\n" + lines.joined(separator: "\n"))
        }
        if let earlier {
            if earlier.sheet.isAlive { out.append("\(desk.ref(for: earlier.host)) still has a sheet open. Keys pointed at \(desk.ref(for: win)) don't reach it; point them at \(desk.ref(for: earlier.host)).") }
        } else if let now = sheetElsewhere(win) {
            let lines = Snapshot.lines(now.host, desk)
            let d = SnapDiff.diff(desk.lastLook(now.host.id), lines)
            desk.saw(lines, in: now.host.id)
            out.append("A sheet opened on another window: \(desk.header(now.host))\n\(d.text)")
        }
        if let shared { out.append(shared) }
        return out.joined(separator: "\n")
    }

    // The sheet holding the app's keys, if it's on a window other than this one. Finder
    // puts Go to Folder on a browser window even when cmd+shift+g was pressed at a Get Info
    // window, and from there Escape meant for "the panel" went to the wrong window.
    private func sheetElsewhere(_ win: Win) -> (sheet: AXUIElement, host: Win)? {
        guard let sheet = AXUIElementCreateApplication(win.pid).element(kAXFocusedWindowAttribute),
              sheet.string(kAXRoleAttribute) == kAXSheetRole else { return nil }
        var top = sheet.element(kAXParentAttribute)
        for _ in 0..<4 where top?.string(kAXRoleAttribute) == kAXSheetRole { top = top?.element(kAXParentAttribute) }
        guard let top, !CFEqual(top, win.el), let host = desk.windows(of: win.app).first(where: { CFEqual($0.el, top) }) else { return nil }
        return (sheet, host)
    }

    private func click(_ ref: String, mouse: Bool, double: Bool, right: Bool, pointer: Bool) throws -> String {
        let (el, win) = try desk.lookup(ref)
        return try acting(win) {
            if right {
                try Input.post(click: el, in: win, double: false, right: true)
                return "Right-clicked \(ref) in the window, so the pointer didn't move. Its menu is in the next snap or shot; Escape closes it."
            }
            // A double-click opens things, and most rows say so through AXOpen on their
            // cell, so try that before borrowing Mike's pointer.
            if double && !mouse && !pointer, let target = openable(el) {
                // Finder's sidebar answers AXOpen with "unsupported" (-25205) and opens
                // the folder anyway, so the error code says nothing. The diff shows if it went.
                target.perform("AXOpen")
                return "Opened \(ref)."
            }
            if pointer {
                try Input.click(el, in: win, double: double)
                return "\(double ? "Double-clicked" : "Clicked") \(ref) with \(userName)'s pointer."
            }
            if mouse || double {
                try Input.post(click: el, in: win, double: double)
                return "\(double ? "Double-clicked" : "Clicked") \(ref) with a click sent to the window, so the pointer didn't move. If nothing changed, --pointer clicks with the real one."
            }
            let role = el.string(kAXRoleAttribute) ?? ""
            let actions = el.actions
            if actions.contains(kAXPressAction) {
                let r = (webTreeRowTarget(el) ?? el).perform(kAXPressAction)
                guard r == .success else { throw CubError("Pressing \(ref) failed (AX error \(r.rawValue)). Try --mouse.") }
                return "Pressed \(ref)."
            }
            if ["AXRow", "AXCell", "AXOutlineRow"].contains(role), el.set(kAXSelectedAttribute, kCFBooleanTrue) == .success {
                return "Selected \(ref). If it should have opened too (Finder's sidebar), use --double."
            }
            if ["AXTextField", "AXTextArea", "AXComboBox"].contains(role), el.set(kAXFocusedAttribute, kCFBooleanTrue) == .success {
                return el.isFocused ? "Focused \(ref)." : "\(ref) didn't take focus from the background. Try --mouse."
            }
            for alt in ["AXPick", "AXConfirm", "AXOpen"] where actions.contains(alt) {
                if el.perform(alt) == .success { return "Did \(alt) on \(ref)." }
            }
            throw CubError("\(ref) has nothing to press (it offers: \(actions.joined(separator: ", "))). Try --mouse.")
        }
    }

    // For windows with nothing in Accessibility, where a position in a shot is all there is
    // to aim at. A plain AX press can't exist here, so it's --mouse's route by default.
    private func click(_ target: String, _ numbers: [String], double: Bool, right: Bool, pointer: Bool) throws -> String {
        let win = try desk.window(target)
        guard let v = Numbers.parse(numbers, counts: [2]) else {
            throw CubError("Give x and y from the window's last shot: `computercub click \(target) 120 340`.")
        }
        let p = try shotPoint(win, target, x: v[0], y: v[1])
        let at = "\(fmt(v[0])),\(fmt(v[1]))", done = right ? "Right-clicked" : double ? "Double-clicked" : "Clicked"
        return try acting(win) {
            if pointer {
                try Input.click(at: p, in: win, double: double)
                return "\(done) \(at) with \(userName)'s pointer."
            }
            Input.focusBehind(win)
            Input.post(clickAt: p, in: win, double: double, right: right, hold: Input.positionHold)
            if right { return "\(done) \(at) in the window, so the pointer didn't move. Take a shot to see its menu; Escape closes it." }
            return "\(done) \(at) with a click sent to the window, so the pointer didn't move. If a shot shows it didn't land, --pointer uses the real one, which takes \(userName)'s pointer."
        }
    }

    private func swipe(_ target: String, _ numbers: [String], pointer: Bool) throws -> String {
        let win = try desk.window(target)
        guard let v = Numbers.parse(numbers, counts: [4]) else {
            throw CubError("Give where to start and end, from the window's last shot: `computercub swipe \(target) 300 900 300 300`.")
        }
        let a = try shotPoint(win, target, x: v[0], y: v[1]), b = try shotPoint(win, target, x: v[2], y: v[3])
        let path = "\(fmt(v[0])),\(fmt(v[1])) to \(fmt(v[2])),\(fmt(v[3]))"
        return try acting(win) {
            if pointer {
                try Input.swipe(from: a, to: b, in: win)
                return "Swiped \(path) with \(userName)'s pointer."
            }
            Input.focusBehind(win)
            Input.post(swipeFrom: a, to: b, in: win)
            // On the phone a drag doesn't scroll a list, which agents kept trying.
            let list = abs(v[3] - v[1]) > abs(v[2] - v[0]) ? " To scroll a list on a phone, use `computercub scroll \(target) down` instead: a drag doesn't." : ""
            return "Swiped \(path) with events sent to the window, so the pointer didn't move.\(list)"
        }
    }

    // A position in the window's last shot, as a point in the window. Refuses rather than
    // guesses: a click somewhere other than where the agent looked can do real damage.
    private func shotPoint(_ win: Win, _ target: String, x: Double, y: Double) throws -> CGPoint {
        guard let map = desk.lastShot(win.id) else {
            throw CubError("Positions come from the window's last shot, and there isn't one. Run `computercub shot \(target)` first.")
        }
        if (win.el.attr(kAXMinimizedAttribute) as? Bool) == true { throw CubError("That window is minimised.") }
        guard let now = win.el.frame, !map.stale(windowSize: now.size) else {
            throw CubError("The window has changed size since its last shot, so that spot has moved. Run `computercub shot \(target)` again.")
        }
        guard map.inPicture(x: x, y: y) else {
            throw CubError("\(fmt(x)),\(fmt(y)) is outside the last shot, which is \(Int(map.size.width))×\(Int(map.size.height)).")
        }
        guard map.inWindow(x: x, y: y) else { throw CubError("\(fmt(x)),\(fmt(y)) is over a menu or popover, not the window. Use `computercub snap \(target)` and click its ref.") }
        return map.clamped(map.point(x: x, y: y), to: now.size)
    }

    private func fmt(_ v: Double) -> String { Numbers.format(v) }

    // A web tree row (ARIA treeitem) answers AXPress by becoming selected, and nothing more:
    // Slack's sidebar row went [selected] and stayed on the old channel. The click handler
    // is on the element inside it (Slack's p-channel_sidebar__channel), so press that.
    private func webTreeRowTarget(_ el: AXUIElement) -> AXUIElement? {
        guard el.string(kAXSubroleAttribute) == "AXOutlineRow" else { return nil }
        var up = el.element(kAXParentAttribute)
        for _ in 0..<40 {
            guard let u = up else { return nil }
            if u.string(kAXRoleAttribute) == "AXWebArea" { break }
            up = u.element(kAXParentAttribute)
        }
        guard up != nil else { return nil }
        return el.elements(kAXChildrenAttribute).first {
            $0.string(kAXSubroleAttribute) != "AXOutlineRow" && $0.actions.contains(kAXPressAction)
        }
    }

    // The element itself, its cells (a row), or the cell around it (a row's text).
    private func openable(_ el: AXUIElement) -> AXUIElement? {
        if el.actions.contains("AXOpen") { return el }
        if let cell = el.elements(kAXChildrenAttribute).first(where: { $0.actions.contains("AXOpen") }) { return cell }
        if let up = el.element(kAXParentAttribute), up.actions.contains("AXOpen") { return up }
        return nil
    }

    private func type(_ ref: String, _ text: String, submit: Bool, keys: Bool, front: Bool) throws -> String {
        let (el, win) = try desk.lookup(ref)
        let role = el.string(kAXRoleAttribute) ?? ""
        if role == "AXSecureTextField" || el.string(kAXSubroleAttribute) == "AXSecureTextField" {
            throw CubError("\(ref) is a password field. Passwords stay with \(userName): use `computercub handoff \(desk.ref(for: win)) \"…\"`.")
        }
        // Keys typed into a control act on it: a space in TextEdit's bold checkbox ticked it,
        // and with nothing to read back it looked like the text went in.
        let controls: Set<String> = [kAXCheckBoxRole, kAXButtonRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole,
                                     kAXSliderRole, "AXLink", kAXImageRole, kAXMenuItemRole, kAXDisclosureTriangleRole, "AXTab"]
        if controls.contains(role) {
            throw CubError("\(ref) is a \(el.string(kAXRoleDescriptionAttribute) ?? role), not a text field, so keys would press it. Not typed. Snap for the field you mean.")
        }
        return try acting(win) {
            // Setting the value is instant and doesn't depend on focus, but the app isn't told:
            // the snap shows the new text while Finder's rename fields carry on as before. So
            // anything that has to take effect goes in as real keys, as Mike would type it.
            if !keys && !submit {
                if !el.isFocused { el.set(kAXFocusedAttribute, kCFBooleanTrue) }
                if el.set(kAXValueAttribute, text as CFString) == .success {
                    return "Set \(ref)'s text directly, so the app may not have noticed yet. --submit or --keys types it for real."
                }
            }
            let forward = try typeKeys(text, into: el, ref: ref, win: win, submit: submit, front: front)
            return "Typed into \(ref) with keys\(forward ? " with the window brought forward" : "")\(submit ? " and pressed Return" : "")."
        }
    }

    // For windows with no refs: keys go to whatever the window has focused, so tap the field
    // first. Nothing can read the text back, so it can't refuse a password field or say the
    // keys landed the way the ref version does.
    private func type(window target: String, _ text: String, submit: Bool, front: Bool) throws -> String {
        let win = try desk.window(target)
        return try acting(win) {
            if win.isMirroring { return try typeOnMirror(win, text, submit: submit, front: front) }
            if !front { Input.focusBehind(win) }
            let remote = win.isRemoteCanvas
            let shifted = text.contains { Input.usKey($0)?.shift == true }
            if remote {
                // The character isn't echoed: this may well be a password.
                guard text.allSatisfy({ Input.usKey($0) != nil }) else {
                    throw CubError("Not typed: \(win.appName) passes keys on to the other computer one key at a time, and some of the text has no key on a US keyboard. Nothing was sent.")
                }
                if shifted && !front && !win.inFront { throw CubError(Self.remoteShift(win, "the text has capitals or symbols, which need Shift")) }
            }
            // Checked before every key: if the viewer isn't in front (it wouldn't come forward,
            // or something took over mid-way), the rest would arrive unshifted.
            let stillFront = {
                guard !remote || !shifted || win.inFront else {
                    throw CubError("Stopped typing: \(win.appName) isn't the active app, so capitals and symbols would arrive on the other computer without Shift. Take a shot to see what went in.")
                }
            }
            let moved = try Input.toWindow(win, front: front) { to in
                if win.sendsKeyCodes { try Input.typeByKey(text, pid: to, shiftKey: remote, before: stillFront) } else { try Input.type(text, pid: to) }
                if submit { try Input.key("return", pid: to, modifierKeys: win.sendsKeyCodes) }
            }
            return "Sent the keys to the window\(moved ? " in front" : "")\(submit ? " and pressed Return" : "")."
        }
    }

    // iPhone Mirroring passes typed text on only through a text link the phone opens to its
    // focused field (see MirrorText), and drops keys when there's none. On 22 Nov the link
    // the phone opened as the mirror connected closed two seconds later, none opened when
    // Spotlight's field took focus or was tapped twice, and three `type`s said "Sent the
    // keys" with nothing on the phone. So the link is checked first, and nothing is sent
    // without one; the mirror logs each change to the phone's field, so that says whether
    // the text went in. Without the log to go on, it sends and says it can't tell.
    private func typeOnMirror(_ win: Win, _ text: String, submit: Bool, front: Bool) throws -> String {
        var link = mirrorLog(win.pid, since: "30m").map(MirrorText.link) ?? .unknown
        // A field tapped a moment ago may not have opened its link yet.
        if link == .closed {
            usleep(700_000)
            if mirrorLog(win.pid, since: "10s").map(MirrorText.link) == .open { link = .open }
        }
        if link == .closed {
            throw CubError("Not typed: iPhone Mirroring has no text link open to a field on the phone, so it would drop the keys (taps and cmd+1/2/3 still work). "
                + "If the field isn't focused, tap it and type again. If it is (the cursor shows), the mirror has lost its link: quit it "
                + "(`osascript -e 'quit app \"iPhone Mirroring\"'`), reopen it in the background with `open -g -a \"iPhone Mirroring\"`, "
                + "wait for it to connect, then focus the field and type again. Nothing was sent.")
        }
        // Return goes the way the text did, with the mirror told it has focus again, since
        // checking the log takes a moment and --front has handed the front back by then.
        func pressReturn() throws {
            if !front { Input.focusBehind(win) }
            try Input.toWindow(win, front: front) { to in try Input.key("return", pid: to, modifierKeys: true) }
        }
        if text.isEmpty {
            guard submit else { return "Nothing to type." }
            try pressReturn()
            return "Pressed Return on the phone."
        }
        if !front { Input.focusBehind(win) }
        Input.wakeKeys(win)
        let started = Date()
        let pasted = Self.pastes(text)
        if pasted {
            try pasteOnPhone(text, win: win)
        } else {
            try Input.toWindow(win, front: front) { to in try Input.typeByKey(text, pid: to) }
        }
        let and = submit ? " and pressed Return" : ""
        // Changed, not changed, or nil when the log couldn't be read, which says nothing either way.
        var landed: Bool? = false
        for _ in 0..<3 where landed == false {
            usleep(250_000)
            landed = mirrorLog(win.pid, since: "15s").map { MirrorText.changed(ndjson: $0, after: started) }
        }
        guard let landed else {
            if submit { try pressReturn() }
            return "\(pasted ? "Pasted it" : "Sent the keys") to the phone\(and), but couldn't read iPhone Mirroring's log to tell whether it went in. Take a shot to check."
        }
        guard landed else {
            throw CubError("Not typed, as far as I can tell: the phone's field didn't change after the \(pasted ? "paste" : "keys")"
                + "\(submit ? ", so Return wasn't pressed" : ""). Take a shot: if the field's still empty, tap it and type again, and if that "
                + "fails too, quit iPhone Mirroring and reopen it with `open -g -a \"iPhone Mirroring\"`.")
        }
        if submit { try pressReturn() }
        return "\(pasted ? "Pasted it" : "Typed it") on the phone\(and). Take a shot to check it reads right."
    }

    // The mirror's text-link log lines from the last `window` (30m, 15s), oldest first, from
    // `log show` (about a second), or nil when it can't be read within a few seconds.
    private func mirrorLog(_ pid: pid_t, since window: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = ["show", "--last", window, "--style", "ndjson",
                       "--predicate", "processID == \(pid) AND subsystem == \"com.apple.screensharing\" AND category == \"RTI\""]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        guard (try? p.run()) != nil else { return nil }
        // Read as it comes, so a full pipe can't hold it up, and give up on it after 4 seconds.
        final class Box: @unchecked Sendable { var data = Data() }
        let box = Box(), read = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { box.data = out.fileHandleForReading.readDataToEndOfFile(); read.signal() }
        let deadline = DispatchTime.now() + 4
        guard exited.wait(timeout: deadline) == .success else {
            p.terminate()
            if exited.wait(timeout: .now() + 0.5) == .timedOut { kill(p.processIdentifier, SIGKILL) }
            return nil
        }
        guard read.wait(timeout: max(deadline, .now() + 0.5)) == .success, p.terminationStatus == 0 else { return nil }
        return String(data: box.data, encoding: .utf8)
    }

    // Text that goes faster and safer as a paste than as keys: long text (each key is a round
    // trip to the phone, and on the Mac a long run of keys is a long run of shortcuts if the
    // field drops focus), anything with a line break (a typed one is Return, which sends in
    // chat apps), and characters with no key on a US keyboard.
    static func pastes(_ text: String) -> Bool {
        text.count > 60 || text.contains("\n") || text.contains { Input.usKey($0) == nil }
    }

    // Puts the text on the Mac's clipboard and presses cmd+v in the mirror, which pastes it
    // on the phone, as Mike would.
    private func pasteOnPhone(_ text: String, win: Win) throws {
        // Give the phone time to fetch it before it's swapped back.
        try onClipboard(text, hold: 1_500_000) {
            Input.focusBehind(win)
            usleep(300_000)
            try Input.key("cmd+v", pid: win.pid, modifierKeys: true)
        }
    }

    // Runs body with the text on the clipboard, then puts Mike's clipboard back the way it
    // was, after hold microseconds for the app to read it.
    private func onClipboard(_ text: String, hold: useconds_t, _ body: () throws -> Void) throws {
        let board = NSPasteboard.general
        let saved = (board.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
        board.clearContents()
        board.setString(text, forType: .string)
        let ours = board.changeCount
        defer {
            usleep(hold)
            // Something else copied meanwhile (Mike, or an app): that's newer, so leave it.
            if board.changeCount == ours {
                board.clearContents()
                board.writeObjects(saved.map { kinds in
                    let item = NSPasteboardItem()
                    for (t, d) in kinds { item.setData(d, forType: t) }
                    return item
                })
            }
        }
        try body()
    }

    // Tries from the background first. Some fields are drawn by a helper process that keys
    // sent to the app never reach (Finder's page for a plugged-in iPhone belongs to
    // com.apple.amp.devicesui, though Accessibility says it's Finder's), and some only start
    // editing on a real click. So check the text landed, and if it didn't, do what Mike
    // would: bring the window up, click the field, and use the keyboard. That takes his
    // focus, so only with --front (or with the app in front already); otherwise it says
    // so and leaves the call to the agent. Returns whether the window came forward.
    //
    // No key goes out until the app says its keyboard focus is in the field (hasKeyFocus).
    // Keys go to the focus, not the field, and in Slack a reply box that hadn't taken it
    // turned a typed sentence into shortcuts: a file picker, the shortcuts panel, search.
    private func typeKeys(_ text: String, into el: AXUIElement, ref: String, win: Win, submit: Bool, front: Bool) throws -> Bool {
        // Set when a key was held back because focus left the field. That isn't a delivery
        // failure for --front to retry: the app moved focus on purpose (a popup, a search).
        var focusLost = false
        // Checked right before every key. With to == nil the key is posted system-wide and goes
        // to whichever app is in front, so that has to still be ours, not just its focus.
        func guardFocus(_ to: pid_t?) throws {
            if to == nil, NSWorkspace.shared.frontmostApplication?.processIdentifier != win.pid {
                focusLost = true
                let now = NSWorkspace.shared.frontmostApplication?.localizedName ?? "another app"
                throw CubError("Stopped typing into \(ref): \(now) came to the front, so the rest would have gone there. Check what did go in with a snap.")
            }
            guard el.hasKeyFocus else {
                focusLost = true
                throw CubError("Stopped typing into \(ref): its keyboard focus moved to \(focusedSummary(pid: win.pid)), "
                    + "so the rest would have gone there. Check what did go in with a snap.")
            }
        }
        func send(_ to: pid_t?, paste: Bool) throws -> Bool {
            try guardFocus(to)
            if !el.selectAllText() {
                // selectAllText is several AX round trips, long enough for focus to move.
                try guardFocus(to)
                try Input.key("cmd+a", pid: to)
            }
            if paste {
                var landed = false
                // The hold is for apps that read the clipboard late, and for text with line
                // breaks, which waitForText can't confirm.
                try onClipboard(text, hold: 500_000) {
                    try guardFocus(to)
                    try Input.key("cmd+v", pid: to)
                    landed = el.waitForText(text)
                }
                return landed
            }
            try Input.type(text, pid: to, before: { try guardFocus(to) })
            return el.waitForText(text)
        }
        func pressReturn(_ to: pid_t?) throws {
            do { try guardFocus(to) } catch {
                throw CubError("Typed into \(ref), but focus moved away (\(win.appName)'s is on \(focusedSummary(pid: win.pid))), so Return wasn't pressed.")
            }
            try Input.key("return", pid: to)
        }
        // A typed line break is Return, which sends in chat apps, and a typed tab moves focus
        // on. Those only go in as a paste, which needs the window in front.
        let pasteOnly = text.contains(where: { $0.isNewline || $0 == "\t" })
        if !el.hasKeyFocus { el.set(kAXFocusedAttribute, kCFBooleanTrue) }
        let focused = el.waitForKeyFocus(0.2)
        var why = focused ? "\(ref) already shows that text, so there's no telling whether keys land"
            : "\(ref) wouldn't take keyboard focus in the background (it's on \(focusedSummary(pid: win.pid)))"
        // If the field already shows this text, there's no telling whether keys landed.
        if pasteOnly { why = "text with a line break or tab only goes in as a paste, which needs the window in front" }
        if focused, !pasteOnly, el.string(kAXValueAttribute) != text {
            var landed = false
            do {
                try Input.toWindow(win, front: false) { to in
                    // Checked again here: aiming the window can move the app's focus.
                    guard el.hasKeyFocus else { return }
                    landed = try send(to, paste: false)
                    if landed && submit { try pressReturn(to) }
                }
                if landed { return false }
                why = el.hasKeyFocus
                    ? "keys sent in the background didn't land in \(ref)" + (el.string(kAXValueAttribute).map { " (it shows \"\(clip($0))\")" } ?? "")
                    : "\(ref) lost keyboard focus to \(focusedSummary(pid: win.pid)) in the background"
            } catch let e as CubError where front {
                // Keys can't get there from the background, and --front says come forward.
                // But if focus moved away mid-way, typing it all again from the front could
                // submit into whatever took it, so that stops here. Same when another app came
                // to the front between that check and a key's own (Input.checkFront).
                if focusLost || Input.frontChanged { throw e }
            }
        }
        if !front && win.pid != NSWorkspace.shared.frontmostApplication?.processIdentifier {
            throw CubError("Not typed: \(why). Bringing the window up to click it would take \(userName)'s focus; if it's worth that, run it again with --front. "
                + "Without --submit or --keys, type just sets the text.")
        }
        try Input.toWindow(win, front: true) { to in
            if !el.hasKeyFocus { el.set(kAXFocusedAttribute, kCFBooleanTrue) }
            // The first click on a page that's just loaded can go unnoticed, hence two tries:
            // one sent to the window, then Mike's pointer if that didn't take.
            for attempt in 0..<2 where !el.waitForKeyFocus(attempt == 0 ? 0.2 : 0.4) {
                if attempt == 0 { try Input.post(click: el, in: win, double: false) } else { try Input.click(el, in: win, double: false) }
            }
            guard el.waitForKeyFocus() else {
                throw CubError("Not typed: clicked \(ref), but \(win.appName)'s keyboard focus is on \(focusedSummary(pid: win.pid)), "
                    + "so keys would have gone there (as shortcuts, in some apps). Nothing was sent. Snap again: the field may have moved or need a click first.")
            }
            // In front, long text goes in as one paste rather than a key per character, so a
            // field that drops focus mid-way can't take the rest as shortcuts.
            guard try send(to, paste: pasteOnly || Self.pastes(text)) else {
                let now = el.string(kAXValueAttribute).map { "\"\(clip($0))\"" } ?? "something else"
                throw CubError("Typed into \(ref), but it shows \(now)\(submit ? ", so Return wasn't pressed" : "").")
            }
            if submit { try pressReturn(to) }
        }
        return true
    }

    private func press(_ target: String, _ combos: [String], front: Bool) throws -> String {
        guard !combos.isEmpty else { throw CubError("Which keys? e.g. `computercub press Finder cmd+shift+g`.") }
        let win: Win
        if Ref.isElement(target) {
            let (el, w) = try desk.lookup(target)
            // Asking again from the background can knock a field out of editing.
            if !el.isFocused { el.set(kAXFocusedAttribute, kCFBooleanTrue) }
            win = w
        } else {
            win = try desk.window(target)
        }
        for c in combos { _ = try Input.parse(c) }  // fail before sending any of them
        // Modifiers reach the other computer only from the front, pressed as keys with their
        // left-key bits (see CGEventFlags.withLeftKeys): from the background cmd+a arrived as "a".
        // Keys go to the picture whatever ref is named in its window (its toolbar buttons).
        let remote = win.isRemoteCanvas
        let modified = combos.filter { (try? Input.parse($0).1.isEmpty) == false }
        // All checked before any key goes, so a list doesn't stop half-pressed.
        if remote, let c = modified.first, !front, !win.inFront { throw CubError(Self.remoteShift(win, "\(c) has a modifier")) }
        // In front already (or asked to come forward), keys behave as Mike's would.
        if front || win.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier {
            return try acting(win) {
                let moved = try Input.toWindow(win, front: front) { to in
                    for c in combos {
                        if remote, modified.contains(c), !win.inFront {
                            throw CubError("Not sent: \(win.appName) isn't the active app, so \(c) would arrive on the other computer as a plain key.")
                        }
                        try Input.key(c, pid: to, modifierKeys: win.sendsKeyCodes)
                    }
                }
                return "Pressed \(combos.joined(separator: " "))\(moved ? " with the window in front" : "")."
            }
        }
        // Cmd+w is the shortcut agents send most, and the window's own close button works
        // from the background. Picking the menu item doesn't: background apps grey out
        // Close (nothing is their key window), and a greyed-out item does nothing even when
        // pressed through AX. Not where cmd+w would close a tab instead: in a browser, or a
        // window with tabs.
        let combo = combos.first?.lowercased().replacingOccurrences(of: "command", with: "cmd") ?? ""
        if !Input.onSheet(win), combos.count == 1, combo == "cmd+w", !hasTabs(win),
           let close = win.el.element(kAXCloseButtonAttribute), (close.attr(kAXEnabledAttribute) as? Bool) != false {
            return try acting(win) {
                close.perform(kAXPressAction)
                return "Pressed cmd+w (the window's close button, so it stayed in the background)."
            }
        }
        return try acting(win) {
            var done: [String] = []
            for c in combos {
                do { done.append(try pressBehind(c, win)) } catch let e as CubError where !done.isEmpty {
                    throw CubError("Pressed \(done.joined(separator: ", ")), but not \(c). \(e.description)")
                }
            }
            return "Pressed \(done.joined(separator: ", ")), with the window left in the background."
        }
    }

    // One key for a window in the background, by whichever route keeps it there. Throws,
    // rather than bringing it forward, when none will: taking Mike's focus is the agent's
    // call to make, with --front.
    private func pressBehind(_ combo: String, _ win: Win) throws -> String {
        let cmd = try Input.parse(combo).1.contains(.maskCommand)
        // The mirror passes keys on to the phone, cmd shortcuts too, but only while it thinks
        // it has focus: without this, only the first of 55 deletes landed. Its Edit menu
        // greys out in the background, so cmd+a goes as keys rather than "Not sent".
        if win.isMirroring, (try Input.menuItem(for: combo, pid: win.pid))?.2 != true {
            Input.focusBehind(win)
            Input.wakeKeys(win)
            try Input.key(combo, pid: win.pid, modifierKeys: true)
            return combo
        }
        // A remote screen's menus are its own (Screen Sharing's Edit › Paste isn't the other
        // Mac's), so every key goes on to the other computer, modifiers pressed as keys.
        if win.isRemoteCanvas {
            guard try Input.parse(combo).1.isEmpty else { throw CubError(Self.remoteShift(win, "\(combo) has a modifier")) }
            try Input.toWindow(win, front: false) { try Input.key(combo, pid: $0) }
            return combo
        }
        let sheet = Input.onSheet(win)
        let retry = "If it's worth taking \(userName)'s focus, run it again with --front."
        // macOS only fires a shortcut in the active app, so press its menu item instead.
        // Not while a sheet's up: the sheet's shortcuts (a file picker's cmd+shift+g) are
        // its own, and the app's menu would act on the window under it.
        if !sheet, try Input.menuItem(for: combo, pid: win.pid) != nil {
            // Menu items act on the app's key window, so point it at ours first, and look
            // again after: some items only light up once there's a window to act on.
            if !Input.aimed(win) { Input.focus(win); usleep(50_000) }
            guard Input.aimed(win) else {
                throw CubError("Not sent: \(win.appName)'s menus would act on another of its windows while it's in the background. \(retry)")
            }
            if let (item, title, enabled) = try Input.menuItem(for: combo, pid: win.pid) {
                guard enabled else {
                    throw CubError("Not sent: \(combo) is \(win.appName)'s \"\(title)\", which is greyed out while it's in the background. A button in the window may do the same from there (snap shows them). \(retry)")
                }
                let mine = NSWorkspace.shared.frontmostApplication
                item.perform(kAXPressAction)
                // Some items bring their app forward themselves (Finder's Go to Folder), so
                // hand Mike's app straight back. What they opened may only work in front.
                usleep(300_000)
                if let mine, mine.processIdentifier != win.pid, NSWorkspace.shared.frontmostApplication?.processIdentifier == win.pid {
                    AXUIElementCreateApplication(mine.processIdentifier).set(kAXFrontmostAttribute, kCFBooleanTrue)
                    mine.activate()
                    return "\(combo) (\"\(title)\" from the menu; \(win.appName) came forward by itself for it and was sent back, and what it opened may only respond with --front)"
                }
                return "\(combo) (\"\(title)\" from the menu)"
            }
        }
        if let how = Input.confirm(combo, in: win) { return "\(combo) (\(how))" }
        if cmd {
            let why = sheet ? "keys for its sheet only get there with the window in front (its buttons and fields work from the background, so click or type into those instead)"
                : "\(win.appName) has no menu item for it, and shortcuts only work in the active app"
            throw CubError("Not sent: \(why). \(retry)")
        }
        try Input.toWindow(win, front: false) { try Input.key(combo, pid: $0) }
        return combo
    }

    // From the background a remote screen passes on the keys but not Shift, Command and
    // the rest: "Privacy" arrived on Tinker Desk as "privacy", and cmd+a as "a".
    static func remoteShift(_ win: Win, _ what: String) -> String {
        "Not sent: \(what), and \(win.appName) only passes modifiers on to the other computer with its window in front "
            + "(from the background they'd arrive as plain keys). If it's worth taking \(userName)'s focus, run it again with --front."
    }

    private func hasTabs(_ win: Win) -> Bool {
        let browsers: Set<String> = ["com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser", "net.imput.helium",
                                     "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser"]
        if browsers.contains(win.app.bundleIdentifier ?? "") { return true }
        func look(_ el: AXUIElement, _ depth: Int) -> Bool {
            for kid in el.elements(kAXChildrenAttribute) {
                if kid.string(kAXRoleAttribute) == kAXTabGroupRole { return true }
                if depth < 2, look(kid, depth + 1) { return true }
            }
            return false
        }
        return look(win.el, 0)
    }

    private func menu(_ appQuery: String, _ path: String?, extra: Bool) throws -> String {
        let app = try desk.findApp(appQuery)
        let name = app.localizedName ?? appQuery
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        let bar = ax.element(kAXMenuBarAttribute)
        // An app with no Dock icon never shows its own menus, so its menu is the one under
        // its item in the menu bar.
        guard let bar, !extra, app.activationPolicy == .regular else { return try menuBarItemMenu(app, path) }
        let parts = menuPath(path)
        var items = bar.elements(kAXChildrenAttribute)
        var trail: [String] = []
        for (i, part) in parts.enumerated() {
            let (item, title) = try menuItem(part, in: items, trail.isEmpty ? "the menu bar" : trail.joined(separator: " > "))
            trail.append(title)
            let submenu = item.elements(kAXChildrenAttribute).first
            if i == parts.count - 1 && submenu == nil {
                if (item.attr(kAXEnabledAttribute) as? Bool) == false { throw CubError("\(trail.joined(separator: " > ")) is greyed out.") }
                // Listing is fine, but a pick here would run with no window to show what it
                // did, on a Mac nobody's watching.
                if screenLocked { throw CubError(ScreenLock.refusal(user: userName)) }
                // Menu items press fine without opening the menu. Only an app with no windows
                // gets the press without one: a stop from Mike on the window it would use has
                // to refuse it, and `try?` swallowed that and pressed the item anyway.
                if !desk.windows(of: app).isEmpty {
                    let win = try desk.window(of: app)
                    return try acting(win) {
                        Input.focus(win)
                        item.perform(kAXPressAction)
                        return "Picked \(trail.joined(separator: " > "))."
                    }
                }
                item.perform(kAXPressAction)
                return "Picked \(trail.joined(separator: " > "))."
            }
            items = submenu?.elements(kAXChildrenAttribute) ?? []
        }
        // Listing: a whole menu, or the menu bar.
        var out = menuLines(items, submenus: !parts.isEmpty)
        if parts.isEmpty, desk.menuBarItem(of: app) != nil {
            out.append("(\(name) also has an item in the menu bar: `computercub menu \"\(name)\" --extra`)")
        }
        return (trail.isEmpty ? "\(name) menus" : trail.joined(separator: " > ")) + "\n" + out.joined(separator: "\n")
    }

    private func menuPath(_ path: String?) -> [String] {
        (path ?? "").split(separator: ">").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // The item a part of a path names: its exact title, or failing that the first it starts.
    private func menuItem(_ part: String, in items: [AXUIElement], _ place: String) throws -> (AXUIElement, String) {
        let norm = { (s: String) in s.lowercased().replacingOccurrences(of: "…", with: "...").trimmingCharacters(in: .whitespaces) }
        let titled = items.map { ($0, $0.string(kAXTitleAttribute) ?? "") }
        guard let hit = titled.first(where: { norm($0.1) == norm(part) }) ?? titled.first(where: { norm($0.1).hasPrefix(norm(part)) }) else {
            let have = titled.map(\.1).filter { !$0.isEmpty }.joined(separator: ", ")
            throw CubError("No \"\(part)\" in \(place). There's: \(have)")
        }
        return hit
    }

    private func menuLines(_ items: [AXUIElement], submenus: Bool) -> [String] {
        items.compactMap { item in
            let v = item.values([kAXTitleAttribute, kAXEnabledAttribute, "AXMenuItemCmdChar", "AXMenuItemCmdModifiers", "AXMenuItemMarkChar", kAXChildrenAttribute])
            guard let title = v[kAXTitleAttribute] as? String, !title.isEmpty else { return nil }
            var s = title
            if let ch = v["AXMenuItemCmdChar"] as? String, !ch.isEmpty, ch != "\u{0}" {
                let m = (v["AXMenuItemCmdModifiers"] as? NSNumber)?.intValue ?? 0
                var keys: [String] = []
                if m & 4 != 0 { keys.append("ctrl") }
                if m & 2 != 0 { keys.append("alt") }
                if m & 1 != 0 { keys.append("shift") }
                if m & 8 == 0 { keys.append("cmd") }
                s += "  (\((keys + [ch.lowercased()]).joined(separator: "+")))"
            }
            if !((v[kAXChildrenAttribute] as? [AXUIElement]) ?? []).isEmpty, submenus { s += " >" }
            if let mark = v["AXMenuItemMarkChar"] as? String, !mark.isEmpty { s += " [checked]" }
            if (v[kAXEnabledAttribute] as? Bool) == false { s += " [disabled]" }
            return s
        }
    }

    // A menu bar app's menu (Mikey Mouse's, Snap It's): its item is pressed, the menu that
    // opens is read or picked from, and closed again, all in one go, since an open menu
    // takes the keyboard. Mike's keys are held meanwhile and handed on after, as for --front.
    // Its items are only in Accessibility while it's open.
    private func menuBarItemMenu(_ app: NSRunningApplication, _ path: String?) throws -> String {
        let name = app.localizedName ?? "That app"
        if screenLocked { throw CubError(ScreenLock.refusal(user: userName)) }
        guard let item = desk.menuBarItem(of: app) else {
            throw CubError("\(name) has no item in the menu bar to open. If it should have one, macOS may be hiding it: System Settings › Menu Bar › "
                + "Allow in the Menu Bar. That's \(userName)'s setting, so ask before turning it on.")
        }
        let parts = menuPath(path)
        let before = Set(desk.windows(of: app).map(\.id))
        let hold = KeyHold.start()
        defer { for e in hold?.release() ?? [] { e.post(tap: .cghidEventTap) } }
        // Opening a menu can hold the press's answer until the menu closes.
        AXUIElementSetMessagingTimeout(item, 0.5)
        item.perform(kAXPressAction)
        guard let menu = openMenu(of: app, item: item) else {
            if let w = desk.windows(of: app).first(where: { !before.contains($0.id) }) {
                return "\(name)'s menu bar item opened a window rather than a menu: \(desk.header(w)). `computercub snap \(desk.ref(for: w))` shows it."
            }
            // A menu that's up but can't be read would keep his keyboard: a second press shuts it.
            if menuOnScreen(app) {
                item.perform(kAXPressAction)
                throw CubError("\(name)'s menu opened but Accessibility couldn't read it, so it was closed again.")
            }
            return "Pressed \(name)'s menu bar item, but no menu or window opened."
        }
        defer { closeMenu(menu, of: app, item: item) }
        var items = menu.elements(kAXChildrenAttribute)
        var trail = [name]
        for (i, part) in parts.enumerated() {
            let (el, title) = try menuItem(part, in: items, trail.count == 1 ? "\(name)'s menu" : trail.joined(separator: " > "))
            trail.append(title)
            let submenu = el.elements(kAXChildrenAttribute).first
            if i == parts.count - 1 && submenu == nil {
                let v = el.values([kAXEnabledAttribute, "AXMenuItemMarkChar"])
                if (v[kAXEnabledAttribute] as? Bool) == false { throw CubError("\(trail.joined(separator: " > ")) is greyed out.") }
                let was = (v["AXMenuItemMarkChar"] as? String).map { !$0.isEmpty } ?? false
                el.perform(kAXPressAction)
                return "Picked \(trail.joined(separator: " > "))\(was ? " (it was checked)" : "")."
            }
            items = submenu?.elements(kAXChildrenAttribute) ?? []
        }
        return trail.joined(separator: " > ") + "\n" + menuLines(items, submenus: true).joined(separator: "\n")
    }

    // The menu a press on a menu bar item opened, which can take a moment to show up. On
    // macOS 27 it's under a second menu bar the app grows while it's open (bar › item ›
    // menu); before, under the item pressed.
    private func openMenu(of app: NSRunningApplication, item: AXUIElement) -> AXUIElement? {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 1)
        let main = ax.element(kAXMenuBarAttribute)
        let isMenu = { (el: AXUIElement) in el.string(kAXRoleAttribute) == kAXMenuRole }
        for _ in 0..<20 {
            let bars = ax.elements(kAXChildrenAttribute).filter { bar in !(main.map { CFEqual($0, bar) } ?? false) }
            for el in [item] + bars.flatMap({ $0.elements(kAXChildrenAttribute) }) {
                if let m = el.elements(kAXChildrenAttribute).first(where: isMenu) { return m }
            }
            usleep(50_000)
        }
        return nil
    }

    // An open menu is a window of the app's at the pop-up menu level (101).
    private func menuOnScreen(_ app: NSRunningApplication) -> Bool {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).contains {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier && ($0[kCGWindowLayer as String] as? Int) == 101
        }
    }

    // Cancel, as Escape would, after a listing, or after a pick that left it up; if it's
    // still there, a second press on its item.
    private func closeMenu(_ menu: AXUIElement, of app: NSRunningApplication, item: AXUIElement) {
        guard menuOnScreen(app) else { return }
        menu.perform(kAXCancelAction)
        for _ in 0..<10 where menuOnScreen(app) { usleep(50_000) }
        if menuOnScreen(app) { item.perform(kAXPressAction) }
    }

    private func scroll(_ target: String, _ direction: String?, at numbers: [String] = [], front: Bool) throws -> String {
        let isRef = Ref.isElement(target)
        let el: AXUIElement, win: Win
        if isRef {
            (el, win) = try desk.lookup(target)
        } else {
            win = try desk.window(target)
            el = win.el
        }
        if !isRef, win.isRemoteCanvas, let direction { return try scrollRemote(win, target, direction, at: numbers, front: front) }
        guard numbers.isEmpty else {
            throw CubError("A position only goes with a remote screen's window (Screen Sharing). Here, scroll a ref or the window: `computercub scroll \(target) \(direction ?? "down")`.")
        }
        guard let direction else {
            guard isRef else { throw CubError("Say up or down, e.g. `computercub scroll \(target) down`.") }
            return try acting(win, settle: false) {
                Input.reveal(el, in: win)
                guard Input.shown(el, in: win) else { throw CubError("\(target) wouldn't scroll into view.") }
                return "Scrolled \(target) into view."
            }
        }
        guard direction == "up" || direction == "down" else { throw CubError("Scroll up or down.") }
        guard let area = scrollArea(around: el) else {
            guard let f = win.el.frame else { throw CubError("Nothing scrolls there.") }
            if isRef || !Snapshot.lines(win, desk).isEmpty {
                // Windows that draw their own scrolling (GPUI apps such as Threadbear and
                // Zed) show buttons to Accessibility but no scroll area, and only what's on
                // screen. They do take wheel events posted to their process, so it's those,
                // over the element or the window's middle, with no pointer or window moved.
                let at: CGPoint
                if isRef, let r = el.frame { at = CGPoint(x: r.midX - f.minX, y: r.midY - f.minY) } else { at = CGPoint(x: f.width / 2, y: f.height / 2) }
                // Over a ref, its column and its band of the window count on their own too,
                // so a small list in a big still window isn't lost under the "more than a
                // sliver" rule; a finer picture for that.
                let parts = isRef ? el.frame.map { [PictureChange.column(of: $0, in: f), PictureChange.band(of: $0, in: f)] } ?? [] : []
                let width = parts.isEmpty ? 64 : 256
                return try acting(win, settle: false) {
                    // A covered GPUI window takes the scroll but doesn't draw it (see
                    // Input.isGPUI), so it's redrawn before the baseline, so changes from
                    // earlier don't pass for this scroll, and again after.
                    let covered = Input.covered(win)
                    if covered { Input.redraw(win) }
                    let before = Shot.thumb(win, width: width)
                    let lines = Wheel.lines(f.height * 0.4, perLine: Input.pointsPerLine, up: direction == "up")
                    Input.post(wheel: lines, at: at, in: win)
                    usleep(250_000)
                    if covered { Input.redraw(win) }
                    // Nothing says whether it landed, so compare the picture.
                    guard let before, let after = Shot.thumb(win, width: width) else {
                        return "Sent \(direction) wheel scrolls to the window, but without Screen Recording I can't see whether it moved. Snap again to check."
                    }
                    guard PictureChange.moved(before, after, width: width) || parts.contains(where: { PictureChange.moved(before, after, width: width, part: $0) }) else {
                        throw CubError("Nothing moved with a wheel scroll sent to \(target) from the background: it may already be at the \(direction == "up" ? "top" : "bottom"), or the app ignores scrolls it didn't get from the pointer. Take a shot to check.")
                    }
                    return "Scrolled \(direction) with wheel scrolls sent to the window, so \(userName)'s pointer stayed put. Snap again to see what came into view."
                }
            }
            // Nothing in Accessibility at all, as under iPhone Mirroring: a wheel scroll
            // over the middle of the window, which the mirror hands the phone.
            return try acting(win, settle: false) {
                // About half the window per scroll, so what was at the edge stays in view.
                let lines = Wheel.lines(f.height / 2, perLine: Input.pointsPerLine, up: direction == "up")
                let mid = CGPoint(x: f.width / 2, y: f.height / 2)
                // From the background first. The mirror hands the phone one short flick per
                // burst of posted wheel events (a lone event did nothing), however many lines
                // the burst says, and ignores the next burst until it's had a pause. So it's
                // bursts with a pause between; each takes about half a second, so it stops at
                // about 40% of the window. Nothing says whether they land, so look at the window
                // after the first, and borrow the pointer if the picture didn't move (the phone
                // still connecting, or a macOS that stops this).
                let before = Shot.thumb(win)
                if let before {
                    Input.focusBehind(win)
                    Input.post(wheel: lines, at: mid, in: win)
                    usleep(300_000)
                    if let after = Shot.thumb(win), PictureChange.moved(before, after, width: 64) {
                        let flicks = min(20, max(1, Int(Wheel.lines(f.height * 0.4, perLine: Input.flickPoints, up: true))))
                        for _ in 1..<flicks {
                            Input.post(wheel: lines, at: mid, in: win)
                            usleep(300_000)
                        }
                        return "Scrolled \(direction) about 40% of the window, with wheel scrolls sent to the window, so \(userName)'s pointer stayed put."
                    }
                }
                if Input.mikeActive() {
                    // Without Screen Recording there's no picture to check, so nothing was sent.
                    if before == nil {
                        throw CubError("Without Screen Recording I can't see whether a scroll sent from the background lands, so I didn't send one. "
                            + "Scrolling with the real pointer would take \(userName)'s mouse, and he's using the Mac, so I didn't do that either. "
                            + "Turn on Screen Recording for ComputerCub (computercub doctor), or wait until he's been away a couple of minutes.")
                    }
                    throw CubError("The phone didn't move with a scroll sent from the background (it may be at the end of the list, or still connecting). "
                        + "Scrolling it with the real pointer would take \(userName)'s mouse, and he's using the Mac, so I didn't. "
                        + "Take a shot to check, try the scroll again, or wait until he's been away a couple of minutes.")
                }
                try Input.scroll(at: mid, lines: lines, in: win)
                return "Scrolled \(direction) about half the window with a wheel scroll, which borrowed \(userName)'s pointer for a moment."
            }
        }
        let bar = area.element(kAXVerticalScrollBarAttribute)
        // Where it got to, so an agent can tell when to stop.
        func whereNow() -> String {
            guard let v = (bar?.attr(kAXValueAttribute) as? NSNumber)?.doubleValue else { return "" }
            return v >= 0.995 ? " (at the bottom)" : v <= 0.005 ? " (at the top)" : " (\(Int(v * 100))% of the way down)"
        }
        return try acting(win, settle: false) {
            // The bar first: System Settings' SwiftUI panes say yes to AXScrollDownByPage and
            // jump to the top instead, so paging through one never got past the first screen.
            if let bar, let now = (bar.attr(kAXValueAttribute) as? NSNumber)?.doubleValue {
                // Nine tenths of what's showing, so a line at the edge stays in view.
                let page = Input.scrollRange(area, vertical: true).map { $0.visible * 0.9 / $0.range } ?? 0.25
                let next = min(1, max(0, now + (direction == "up" ? -page : page)))
                if bar.set(kAXValueAttribute, NSNumber(value: next)) == .success {
                    usleep(150_000)
                    return "Scrolled \(direction) a page\(whereNow())."
                }
            }
            let action = direction == "up" ? "AXScrollUpByPage" : "AXScrollDownByPage"
            if area.actions.contains(action), area.perform(action) == .success {
                usleep(150_000)
                return "Scrolled \(direction) a page\(whereNow())."
            }
            try Input.toWindow(win, front: front) { try Input.key(direction == "up" ? "pageup" : "pagedown", pid: $0) }
            return "Pressed \(direction == "up" ? "Page Up" : "Page Down")."
        }
    }

    // Another computer's screen, where the list to scroll is wherever it is in the picture:
    // over the point given (from the last shot), or the window's middle. Screen Sharing
    // ignored wheel events posted to it ("Nothing moved"), as iPhone Mirroring does, so it's
    // the real pointer over it, which takes Mike's for a moment.
    private func scrollRemote(_ win: Win, _ target: String, _ direction: String, at numbers: [String], front: Bool) throws -> String {
        guard direction == "up" || direction == "down" else { throw CubError("Scroll up or down.") }
        if (win.el.attr(kAXMinimizedAttribute) as? Bool) == true { throw CubError("That window is minimised.") }
        guard let f = win.el.frame else { throw CubError("Can't tell where that window is on screen.") }
        let p: CGPoint
        if numbers.isEmpty {
            p = CGPoint(x: f.width / 2, y: f.height / 2)
        } else {
            guard let v = Numbers.parse(numbers, counts: [2]) else {
                throw CubError("Give x and y from the window's last shot, over the list to scroll: `computercub scroll \(target) down 800 500`.")
            }
            p = try shotPoint(win, target, x: v[0], y: v[1])
        }
        let lines = Wheel.lines(f.height * 0.3, perLine: Input.pointsPerLine, up: direction == "up")
        // Straight to the pointer: a picture check can't tell a scroll from the other
        // computer's own animation, and posted wheels never moved Screen Sharing.
        return try acting(win, settle: false) {
            guard front || !Input.mikeActive() else {
                throw CubError("Not scrolled: \(win.appName) only passes a scroll on to the other computer with the real pointer over it, and \(userName) is using the Mac. "
                    + "If it's worth taking his pointer for a moment, run it again with --front.")
            }
            try Input.scroll(at: p, lines: lines, in: win)
            return "Scrolled \(direction) with the real pointer over that spot, which borrowed \(userName)'s pointer for a moment. Shot again to see what came into view."
        }
    }

    // The element's own scroll area if it's in one, otherwise the window's biggest.
    private func scrollArea(around el: AXUIElement) -> AXUIElement? {
        var cur: AXUIElement? = el
        while let c = cur {
            let role = c.string(kAXRoleAttribute)
            if role == "AXScrollArea" { return c }
            if role == "AXWindow" { break }
            cur = c.element(kAXParentAttribute)
        }
        var best: (AXUIElement, CGFloat)?
        var queue = [el], seen = 0
        while !queue.isEmpty, seen < 3000 {
            let n = queue.removeFirst()
            seen += 1
            // Role and children in one round trip; this walk covers the whole window.
            let v = n.values([kAXRoleAttribute, kAXChildrenAttribute])
            if v[kAXRoleAttribute] as? String == "AXScrollArea" {
                if let f = n.frame, f.width * f.height > (best?.1 ?? 0) { best = (n, f.width * f.height) }
                continue
            }
            queue += v[kAXChildrenAttribute] as? [AXUIElement] ?? []
        }
        return best?.0
    }

    // There's no accessibility action for dragging, so this is a real mouse drag: the
    // window comes forward (a borrow, so Mike's keys are held and his app handed back after),
    // and the pointer goes back where it was afterwards.
    private func drag(_ from: String, _ to: String) throws -> String {
        let (src, win) = try desk.lookup(from)
        let dest = Ref.isElement(to) ? try desk.lookup(to) : nil
        let destWin = dest == nil ? try desk.window(to) : nil
        return try acting(win) {
            // Scrolled into view first, through Accessibility, which needs no borrow: inside
            // one, every second counts against KeyHold's 5 (Gemini's review, 1 Dec 2026).
            Input.reveal(src, in: win)
            try Input.inFront(win) {
                // Points come after raising and scrolling, which both move things.
                guard Input.shown(src, in: win), let a = grabPoint(src) else { throw CubError("\(from) is out of view. Not dragging.") }
                let b: CGPoint
                if let dest {
                    guard let p = grabPoint(dest.el) else { throw CubError("Can't tell where \(to) is on screen.") }
                    b = p
                } else {
                    guard let f = destWin?.el.frame else { throw CubError("Can't tell where \(to) is on screen.") }
                    b = CGPoint(x: f.midX, y: f.midY)
                }
                for (p, name) in [(a, from), (b, to)] {
                    if let owner = Input.owner(at: p), owner != win.pid, name == from || desk.windowOwner(to) != owner {
                        let app = NSRunningApplication(processIdentifier: owner)?.localizedName ?? "another app"
                        throw CubError("\(app) is on top of \(name), so the drag would land there. Not dragging.")
                    }
                }
                Input.drag(from: a, to: b)
            }
            return "Dragged \(from) onto \(to) with the mouse."
        }
    }

    // Where to take hold of an element. In a list, the middle of a row is often
    // empty space, where a drag draws a selection box (Finder's list view), so
    // grab the row's icon or name instead.
    private func grabPoint(_ el: AXUIElement) -> CGPoint? {
        let role = el.string(kAXRoleAttribute) ?? ""
        if role == "AXRow" || role == "AXCell" {
            var queue = el.elements(kAXChildrenAttribute), seen = 0
            while !queue.isEmpty, seen < 40 {
                let k = queue.removeFirst()
                seen += 1
                let r = k.string(kAXRoleAttribute) ?? ""
                if ["AXImage", "AXTextField", "AXStaticText"].contains(r), let f = k.frame, f.width > 0 {
                    return CGPoint(x: f.midX, y: f.midY)
                }
                queue += k.elements(kAXChildrenAttribute)
            }
        }
        guard let f = el.frame, f.width > 0 else { return nil }
        return CGPoint(x: f.midX, y: f.midY)
    }

    private func move(_ target: String, _ numbers: [String]) throws -> String {
        let win = try desk.window(target)
        guard let v = Numbers.parse(numbers, counts: [2, 4]) else {
            throw CubError("Give x and y (top-left, in points), and optionally width and height: `computercub move \(target) 100 80 1200 800`.")
        }
        var p = CGPoint(x: v[0], y: v[1])
        guard win.el.set(kAXPositionAttribute, AXValueCreate(.cgPoint, &p)!) == .success else {
            throw CubError("\(win.appName) wouldn't move that window.")
        }
        if v.count == 4 {
            var s = CGSize(width: v[2], height: v[3])
            win.el.set(kAXSizeAttribute, AXValueCreate(.cgSize, &s)!)
        }
        usleep(150_000)
        return "Moved " + desk.describe(win, focused: nil)
    }

    private func shot(_ target: String, max: Int) throws -> String {
        let el: AXUIElement?, win: Win
        if Ref.isElement(target) {
            let found = try desk.lookup(target)
            (el, win) = (found.el, found.win)
        } else {
            (el, win) = (nil, try desk.window(target))
        }
        let shared = desk.sharedWith(win)
        // A covered GPUI window's picture is whatever it last drew, so a shot of it could
        // show a page it has since left, and a click aimed from it would land wrong.
        if Input.isGPUI(win.pid), Input.covered(win) { Input.redraw(win) }
        // An element with no frame isn't the whole window either. Read once: it could be
        // gone by a second read.
        let crop = el?.frame
        if el != nil, crop == nil { throw CubError("\(target) doesn't say where it is, so there's nothing of it to shoot. Shoot the whole window.") }
        let taken = try Shot.capture(win, crop: crop, maxSide: max, overlays: desk.overlays(of: win))
        desk.took(taken.map, in: win.id)
        return [taken.line, shared].compactMap { $0 }.joined(separator: "\n")
    }

    private func handoff(_ a: Args, agent: String?, session: pid_t?) throws -> String {
        let target = try a.at(0, "a window")
        let message = try a.at(1, "what \(userName) needs to do")
        let wait = try a.flags["wait"].map { given in
            guard let s = Numbers.seconds(given) else { throw CubError("--wait takes seconds, such as `--wait 300`.") }
            return s
        }
        guard !Thread.isMainThread else { throw CubError("handoff needs the ComputerCub app; run the installed `computercub`.") }
        if screenLocked { throw CubError(ScreenLock.refusal(user: userName)) }
        // He's done it, and this caller hasn't heard: say so (with what changed, if the
        // window's still there), and count it heard, and the changes seen, only once the
        // reply has reached the caller, so one that's gone by then can run it again.
        func done(_ request: Int, in id: CGWindowID) -> String {
            let (reply, seen) = work.sync { () -> (String, [String]?) in
                desk.agent = agent
                desk.session = session
                guard let win = desk.window(id: id), win.el.isAlive else { return ("\(userName)'s done; that window has closed.", nil) }
                return finished(win)
            }
            Service.afterReply {
                Handoffs.shared.heard(request, session: session, target: target)
                if let seen { self.work.sync { self.desk.session = session; self.desk.saw(seen, in: id) } }
            }
            return reply
        }
        // The same command run again after he clicked Done, wherever that window has got
        // to (signing in often closes it).
        if let d = Handoffs.shared.claim(session: session, target: target, message: message) { return done(d.request, in: d.window) }
        let (win, label) = try work.sync { () throws -> (Win, String) in
            desk.agent = agent
            desk.session = session
            let w = try desk.window(target)
            return (w, desk.header(w))
        }
        let (step, request) = Handoffs.shared.ask(window: win.id, session: session, target: target, message: message)
        // Looking the window up put the "agent at work" mark back; it's Mike's turn in there.
        Marks.shared.hide(win.id)
        switch step {
        case .busy(let other):
            throw CubError("\(userName) already has a handoff open on \(label): \"\(other)\". Wait for that one (`--wait`), then ask for this.")
        case .alreadyDone: return done(request, in: win.id)
        case .show, .alreadyUp: break
        }
        let frame = win.el.frame
        // In turn with other commands, so his window doesn't come forward in the middle of
        // one typing into another window of the app; and the check and the raise on the
        // main thread, where Done is clicked, so he can't click it in between and then find
        // the window pulled back in front of him.
        work.sync {
            DispatchQueue.main.sync {
                guard Handoffs.shared.pending(window: win.id, request: request) else { return }
                Input.bringForward(win)
                Handoffs.shared.show(window: win.id, request: request, message: message, near: frame)
            }
        }
        guard let wait else {
            return "Over to \(userName) in \(label): \(message)\nThe panel stays up until they click Done. `--wait 300` waits for that."
        }
        guard Handoffs.shared.wait(window: win.id, request: request, timeout: wait, gone: Service.callerGone) else {
            return "Still with \(userName) after \(Numbers.format(wait)) s. Run the same command to keep waiting."
        }
        return done(request, in: win.id)
    }

    // On the work queue: what changed while Mike was in there, and the look to remember.
    private func finished(_ win: Win) -> (String, [String]) {
        let lines = Snapshot.lines(win, desk)
        let d = SnapDiff.diff(desk.lastLook(win.id), lines)
        return ("\(userName)'s done.\n\(desk.header(win))\(d.full ? "" : " (changes)")\n\(d.text)", lines)
    }
}
