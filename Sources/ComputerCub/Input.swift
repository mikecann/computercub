import AppKit
import ApplicationServices
import ComputerCubCore

// Keys and the mouse. Keys go straight to the app's process (CGEvent.postToPid), so they
// land in that app even when Mike is typing somewhere else. The mouse can't do that: a
// real click lands on whatever is on top, so it's the last resort.
enum Input {
    // US layout virtual key codes.
    static let codes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34,
        "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46,
        ".": 47, "`": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
        "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101,
        "f10": 109, "f11": 103, "f12": 111,
    ]

    static func parse(_ combo: String) throws -> (CGKeyCode, CGEventFlags) {
        var parts = combo.lowercased().split(separator: "+").map(String.init)
        if combo.hasSuffix("++") { parts.append("=") }  // cmd++ means cmd and the + key
        guard let key = parts.popLast(), let code = codes[key] else {
            throw CubError("Don't know the key in \"\(combo)\". Try things like cmd+shift+g, return, escape, tab, down, f5.")
        }
        var flags: CGEventFlags = []
        for m in parts {
            switch m {
            case "cmd", "command": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "alt", "opt", "option": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            case "fn": flags.insert(.maskSecondaryFn)
            default: throw CubError("Don't know the modifier \"\(m)\" in \"\(combo)\".")
            }
        }
        return (code, flags)
    }

    // A nil pid posts to the whole system, as a real keyboard would: see toWindow.
    private static func post(_ e: CGEvent, _ pid: pid_t?) {
        if let pid { e.postToPid(pid) } else { e.post(tap: .cghidEventTap) }
    }

    // While toWindow sends keys system-wide, the app that has to stay in front for them.
    // toWindow checks once, but a click of Mike's or an app activating itself can change
    // the front app mid-way, and the rest of the text (and Return) then went into his app.
    // So every key checks first, before any of its events go: typeKeys has done that since
    // 2c812df, but `type <window>`, `press` and the mirror's typing didn't. Keys posted to
    // a pid go to that app whatever's in front, so they don't check.
    private static var keysFor: pid_t?
    // Set when that check stopped the keys, so a caller with a fallback (typeKeys' retry
    // from the front) knows not to type it all again.
    static var frontChanged = false

    private static func checkFront(_ pid: pid_t?) throws {
        guard pid == nil, let want = keysFor, NSWorkspace.shared.frontmostApplication?.processIdentifier != want else { return }
        frontChanged = true
        let now = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Another app"
        let mine = NSRunningApplication(processIdentifier: want)?.localizedName ?? "the window"
        throw CubError("Stopped: \(now) came to the front, so the rest wasn't typed (it would have gone there). A snap or shot of \(mine) shows what did go in.")
    }

    // modifierKeys also presses and lets go of the modifiers themselves, as a keyboard does.
    // iPhone Mirroring needs that for cmd: it passes keys on to the phone as a hardware
    // keyboard, and cmd+a with only the flag set arrived as a plain "a".
    static func key(_ combo: String, pid: pid_t?, modifierKeys: Bool = false) throws {
        let (code, parsed) = try parse(combo)
        try checkFront(pid)
        let flags = modifierKeys ? parsed.withLeftKeys : parsed
        let src = CGEventSource(stateID: .hidSystemState)
        guard let down = KeyEvent.key(code, down: true, flags: flags, source: src),
              let up = KeyEvent.key(code, down: false, flags: flags, source: src) else {
            throw CubError("Couldn't make a key event. Does ComputerCub have Accessibility?")
        }
        let mods = modifierKeys ? modifiers(parsed) : []
        var held: CGEventFlags = []
        for (m, f) in mods {
            held.insert(f)
            if let e = CGEvent(keyboardEventSource: src, virtualKey: m, keyDown: true) { e.type = .flagsChanged; e.flags = held.withLeftKeys; post(e, pid) }
            usleep(15_000)
        }
        post(down, pid)
        usleep(12_000)
        post(up, pid)
        usleep(15_000)
        for (m, f) in mods.reversed() {
            held.remove(f)
            if let e = CGEvent(keyboardEventSource: src, virtualKey: m, keyDown: false) { e.type = .flagsChanged; e.flags = held.withLeftKeys; post(e, pid) }
            usleep(15_000)
        }
        usleep(15_000)
    }

    // The left-hand modifier keys for a set of flags.
    static func modifiers(_ flags: CGEventFlags) -> [(CGKeyCode, CGEventFlags)] {
        [(55, .maskCommand), (56, .maskShift), (58, .maskAlternate), (59, .maskControl)].filter { flags.contains($0.1) }
    }

    // The US key and shift for a character, for apps that read the key code rather than
    // the text an event carries (iPhone Mirroring, below).
    static func usKey(_ ch: Character) -> (CGKeyCode, shift: Bool)? {
        let shifted: [Character: Character] = ["~": "`", "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7",
            "*": "8", "(": "9", ")": "0", "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",",
            ">": ".", "?": "/"]
        if ch == " " { return (49, false) }
        if ch == "\n" { return (36, false) }
        if ch == "\t" { return (48, false) }
        if let base = shifted[ch], let code = codes[String(base)] { return (code, true) }
        let lower = Character(ch.lowercased())
        guard let code = codes[String(lower)], lower.isASCII else { return nil }
        return (code, ch.isUppercase)
    }

    // iPhone Mirroring passes keys on to the phone as a hardware keyboard would, by key code,
    // ignoring the text a posted event carries: text sent as key code 0 with a Unicode string
    // came out on the phone as "Aaaaa…". And Return posted as a key while the letters went as
    // text landed a letter late ("here.M\ny"). So every character goes as its real key, held
    // for a moment and in one steady stream, the way a person types. Throws, before sending
    // anything, for characters with no key on a US keyboard.
    //
    // shiftKey also presses Shift itself around a capital, flagged as the left Shift key, as
    // a keyboard does: Screen Sharing passes the other Mac the modifier keys it sees go down,
    // and ignored a plain shift flag ("Privacy" arrived as "privacy").
    static func typeByKey(_ text: String, pid: pid_t?, shiftKey: Bool = false, before: () throws -> Void = {}) throws {
        let keys = try text.map { ch -> (CGKeyCode, Bool, [UniChar]) in
            guard let (code, shift) = usKey(ch) else {
                throw CubError("There's no key for \"\(ch)\" on a US keyboard.")
            }
            return (code, shift, Array(String(ch).utf16))
        }
        let src = CGEventSource(stateID: .hidSystemState)
        func pressShift(_ down: Bool) {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: 56, keyDown: down) else { return }
            e.type = .flagsChanged
            e.flags = down ? CGEventFlags.maskShift.withLeftKeys : []
            post(e, pid)
            usleep(15_000)
        }
        for (code, shift, units) in keys {
            try before()
            try checkFront(pid)
            if shift && shiftKey { pressShift(true) }
            for down in [true, false] {
                let flags: CGEventFlags = shift ? (shiftKey ? CGEventFlags.maskShift.withLeftKeys : .maskShift) : []
                guard let e = KeyEvent.key(code, down: down, flags: flags, source: src) else { continue }
                e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                post(e, pid)
                usleep(down ? 12_000 : 18_000)
            }
            if shift && shiftKey { pressShift(false) }
        }
    }

    // before runs ahead of every character and can throw to stop: `type` uses it to stop the
    // moment the field loses keyboard focus, so the rest can't land elsewhere as shortcuts.
    static func type(_ text: String, pid: pid_t?, before: () throws -> Void = {}) throws {
        let src = CGEventSource(stateID: .hidSystemState)
        for ch in text {
            try before()
            try checkFront(pid)
            if ch == "\n" { try key("return", pid: pid); continue }
            if ch == "\t" { try key("tab", pid: pid); continue }
            for down in [true, false] {
                // KeyEvent.text sets no modifiers; left to the source, a stuck cmd made them shortcuts.
                guard let e = KeyEvent.text(ch, down: down, source: src) else { continue }
                post(e, pid)
            }
            usleep(6_000)
        }
    }

    // Keys and menu items go to the app's key window, which isn't always the one we mean:
    // Chrome's is often a tiny invisible helper. This points the app at our window
    // without bringing the app in front of whatever Mike is doing.
    static func focus(_ win: Win) {
        win.el.set(kAXMainAttribute, kCFBooleanTrue)
        win.el.set(kAXFocusedAttribute, kCFBooleanTrue)
        AXUIElementCreateApplication(win.pid).set(kAXFocusedWindowAttribute, win.el)
    }

    // Keys sent to an app go to its key window, whatever we asked for. Pointing it at ours
    // from the background usually works, but not when ours is minimised or the key window
    // sits on another Space: then cmd+w closed Mike's Downloads window instead. So check
    // where keys will land, bring the window forward if that's what it takes, and send
    // nothing if they still wouldn't reach it. Returns whether it came forward, which
    // without `front` it only does when the app's already in front.
    //
    // body gets the pid to post keys to. A sheet is often an Open or Save panel run by a
    // separate process (openAndSavePanelService, for every sandboxed app, System Settings
    // included), and keys posted to the app never reach it: cmd+shift+g did nothing. So
    // keys for a sheet go in with the window in front, posted as a real keyboard's (nil).
    // So do all keys once the window's in front: Finder's page for a plugged-in iPhone is
    // drawn by a helper process too, with nothing in Accessibility to give that away.
    @discardableResult
    static func toWindow(_ win: Win, front: Bool, _ body: (pid_t?) throws -> Void) throws -> Bool {
        // This call's, not one before it (Gemini's review, 1 Dec 2026).
        frontChanged = false
        if (win.el.attr(kAXMinimizedAttribute) as? Bool) == true {
            throw CubError("That window is minimised, so keys would go to another one. Not sending them.")
        }
        // Already aimed (perhaps at a sheet on it): leave focus be, or we'd pull it off the sheet.
        if !aimed(win) {
            focus(win)
            usleep(50_000)
        }
        let sheet = onSheet(win)
        if !front && !sheet && aimed(win) {
            try body(win.pid)
            return false
        }
        // Coming forward takes Mike's focus mid-task, so it's only on the agent's say-so.
        // Unless the app's in front anyway: then there's nothing of his to take.
        if !front && NSWorkspace.shared.frontmostApplication?.processIdentifier != win.pid {
            let why = sheet ? "keys for its sheet only get there with the window in front (its buttons and fields work from the background, so click or type into those instead)"
                : "\(win.appName) sends its keys to another of its windows while it's in the background"
            throw CubError("Not sent: \(why). If it's worth taking \(userName)'s focus, run it again with --front.")
        }
        try inFront(win) {
            // An app that's just come forward can take a moment to settle on a key window.
            if !aimed(win) {
                focus(win)
                usleep(250_000)
            }
            guard aimed(win) else {
                // Some panels (Finder's Go to Folder) take the keys without being in the
                // app's AX window list, so they're invisible to snap; say so.
                let key = AXUIElementCreateApplication(win.pid).element(kAXFocusedWindowAttribute)
                let other = key?.string(kAXTitleAttribute).flatMap { $0.isEmpty ? nil : "\"\($0)\"" }
                    ?? "a panel or popup that isn't in its window list (Escape usually closes it)"
                throw CubError("\(win.appName)'s keys are going to \(other), not that window. Not sending them.")
            }
            // Posted system-wide, keys go to whatever's in front, so make sure it's us, and
            // that it stays us for every key (checkFront).
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == win.pid else {
                guard !onSheet(win) else {
                    throw CubError("\(win.appName) wouldn't come to the front, and keys for its sheet only get there from the front. Not sending them.")
                }
                try body(win.pid)
                return
            }
            let outer = keysFor
            keysFor = win.pid
            defer { keysFor = outer }
            try body(nil)
        }
        return true
    }

    // True when keys will land in the window or a sheet on it. While a sheet's up (a
    // Save or Open panel, or System Settings' file picker on its Search Privacy sheet)
    // the app's focused window is the sheet, whose parent is the window, or another sheet.
    static func aimed(_ win: Win) -> Bool {
        isOrSheetOf(AXUIElementCreateApplication(win.pid).element(kAXFocusedWindowAttribute), win)
    }

    // The window itself, or a sheet on it (sheets can stack a few deep).
    private static func isOrSheetOf(_ start: AXUIElement?, _ win: Win) -> Bool {
        var w = start
        for _ in 0..<4 {
            guard let k = w else { return false }
            if CFEqual(k, win.el) { return true }
            guard k.string(kAXRoleAttribute) == kAXSheetRole else { return false }
            w = k.element(kAXParentAttribute)
        }
        return false
    }

    static func onSheet(_ win: Win) -> Bool {
        AXUIElementCreateApplication(win.pid).element(kAXFocusedWindowAttribute)?.string(kAXRoleAttribute) == kAXSheetRole
    }

    // The app's menu item for a shortcut, which can be pressed with the app in the
    // background, unlike the shortcut itself. Skips the Apple menu: its items (Lock
    // Screen, Force Quit) are the Mac's, not the app's.
    static func menuItem(for combo: String, pid: pid_t) throws -> (item: AXUIElement, title: String, enabled: Bool)? {
        let (code, flags) = try parse(combo)
        let key = combo.hasSuffix("++") ? "=" : (combo.lowercased().split(separator: "+").last.map(String.init) ?? "")
        guard let want = MenuShortcut(key: key, keyCode: Int(code), cmd: flags.contains(.maskCommand), shift: flags.contains(.maskShift),
                                      option: flags.contains(.maskAlternate), control: flags.contains(.maskControl)),
              let bar = AXUIElementCreateApplication(pid).element(kAXMenuBarAttribute) else { return nil }
        var queue = Array(bar.elements(kAXChildrenAttribute).dropFirst()), seen = 0
        while !queue.isEmpty, seen < 3000 {
            let el = queue.removeFirst()
            seen += 1
            let v = el.values([kAXTitleAttribute, kAXEnabledAttribute, "AXMenuItemCmdChar", "AXMenuItemCmdModifiers", "AXMenuItemCmdVirtualKey", kAXChildrenAttribute])
            if want.matches(char: v["AXMenuItemCmdChar"] as? String, modifiers: (v["AXMenuItemCmdModifiers"] as? NSNumber)?.intValue,
                            virtualKey: (v["AXMenuItemCmdVirtualKey"] as? NSNumber)?.intValue) {
                return (el, v[kAXTitleAttribute] as? String ?? combo, (v[kAXEnabledAttribute] as? Bool) != false)
            }
            queue += (v[kAXChildrenAttribute] as? [AXUIElement]) ?? []
        }
        return nil
    }

    // Return and Escape as the focused control's own Confirm and Cancel, or, on a sheet,
    // its default and cancel buttons. Both work in the background, where the keys
    // themselves can't reach a sheet. Nil when neither is there.
    static func confirm(_ combo: String, in win: Win) -> String? {
        let k = combo.lowercased()
        let ok = k == "return" || k == "enter"
        guard ok || k == "escape" || k == "esc" else { return nil }
        let app = AXUIElementCreateApplication(win.pid)
        if let el = app.element(kAXFocusedUIElementAttribute), belongs(el, to: win) {
            let action = ok ? "AXConfirm" : "AXCancel"
            if el.actions.contains(action), el.perform(action) == .success { return action }
        }
        // File pickers run in another process and leave AXCancelButton empty, so for
        // Escape, look for the button by name. Return has nothing as safe to go on.
        if onSheet(win), let sheet = app.element(kAXFocusedWindowAttribute),
           let button = sheet.element(ok ? kAXDefaultButtonAttribute : kAXCancelButtonAttribute) ?? (ok ? nil : cancelButton(in: sheet)),
           (button.attr(kAXEnabledAttribute) as? Bool) != false, button.perform(kAXPressAction) == .success {
            return "the sheet's \(button.string(kAXTitleAttribute).map { "\"\($0)\"" } ?? (ok ? "default" : "cancel")) button"
        }
        return nil
    }

    private static func cancelButton(in sheet: AXUIElement) -> AXUIElement? {
        var queue = sheet.elements(kAXChildrenAttribute), seen = 0
        while !queue.isEmpty, seen < 400 {
            let el = queue.removeFirst()
            seen += 1
            if el.string(kAXRoleAttribute) == kAXButtonRole, el.string(kAXTitleAttribute) == "Cancel" { return el }
            queue += el.elements(kAXChildrenAttribute)
        }
        return nil
    }

    // Whether an element is in the window, or a sheet on it.
    private static func belongs(_ el: AXUIElement, to win: Win) -> Bool { isOrSheetOf(el.element(kAXWindowAttribute), win) }

    // MARK: Is Mike at the Mac?

    // ComputerCub's borrows of the real pointer or the front app, which the idle clock
    // counts as input too: see Presence.
    static var presence = Presence()

    // Seconds since the last key or mouse input, the HIDIdleTime `ioreg -c IOHIDSystem` shows.
    // nil when it can't be read.
    static func idleSeconds() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let ns = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? NSNumber
        return ns.map { $0.doubleValue / 1e9 }
    }

    // Whether an ordinary or floating window above this one overlaps it (layers under the
    // Dock's 20; floating panels are 3). Bounds don't need Screen
    // Recording, so this works without it.
    static func covered(_ win: Win) -> Bool {
        guard win.id != 0, let f = win.el.frame else { return false }
        let above = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .excludeDesktopElements], CGWindowID(win.id)) as? [[String: Any]] ?? []
        return above.contains { w in
            // Not ComputerCub's own: the outline around the window an agent is in sits above it.
            guard (w[kCGWindowOwnerPID as String] as? Int32) != getpid(), (0..<20).contains(w[kCGWindowLayer as String] as? Int ?? -1), (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return false }
            return r.intersects(f)
        }
    }

    // GPUI apps (Threadbear, Zed) stop drawing a window that's covered: it still takes
    // events, but its picture stays as it was until it's resized. Their binaries carry
    // GPUI's own view class name, which is the cheapest sure sign.
    // Kept per program file rather than per process, so a reused process number can't
    // carry an old answer over.
    private static var gpui: [String: Bool] = [:]
    static func isGPUI(_ pid: pid_t) -> Bool {
        guard let url = NSRunningApplication(processIdentifier: pid)?.executableURL else { return false }
        if let known = gpui[url.path] { return known }
        let found = (try? Data(contentsOf: url, options: .alwaysMapped))?.range(of: Data("GPUIView".utf8)) != nil
        gpui[url.path] = found
        return found
    }

    // Makes a covered GPUI window draw what it has, still behind: a point taller and back.
    static func redraw(_ win: Win) {
        guard let f = win.el.frame else { return }
        var taller = CGSize(width: f.width, height: f.height + 1), back = f.size
        guard win.el.set(kAXSizeAttribute, AXValueCreate(.cgSize, &taller)!) == .success else { return }
        usleep(150_000)
        win.el.set(kAXSizeAttribute, AXValueCreate(.cgSize, &back)!)
        usleep(250_000)
    }

    // Whether Mike has used the Mac in the last two minutes. When the last input was one of
    // ComputerCub's own borrows made while he was away, he still is.
    // A clock that can't be read says he's here: "away" is what lets a borrow take his
    // pointer, so not knowing mustn't say that.
    static func mikeActive(within seconds: Double = 120) -> Bool {
        guard let idle = idleSeconds() else { return true }
        return presence.active(idle: idle, now: Date(), within: seconds)
    }

    // His last input as a borrow starts; now, when the clock can't be read (see mikeActive).
    private static func humanNow() -> Date? {
        guard let idle = idleSeconds() else { return Date() }
        return presence.lastInput(idle: idle, now: Date())
    }

    // Some keys only work in the active app (Chrome's cmd+w needs a key window, which an
    // app in the background doesn't have). This brings the window forward just for
    // them, then gives Mike back whatever he had in front.
    // While it's borrowed, Mike's own typing would land in that window: a stray letter
    // went into a TextEdit document, and in System Settings a space flips the focused
    // switch. So his keys are held meanwhile and replayed once he has his app back.
    static func inFront<T>(_ win: Win, _ body: () throws -> T) rethrows -> T {
        // Before anything's posted, while the idle clock is still his.
        let human = humanNow()
        let previous = NSWorkspace.shared.frontmostApplication
        let hold = KeyHold.start()
        bringForward(win)
        // Usually a third of a second, but a busy Mac took over one for System Settings.
        for i in 0..<15 {
            usleep(100_000)
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier != win.pid else { break }
            if i == 7 { win.app.activate() }
        }
        usleep(150_000)
        defer {
            usleep(250_000)
            let mine = previous?.processIdentifier
            // An app he brought forward meanwhile is where he is now: not taken off him
            // to hand back the one he left, and his held keys are for it.
            let then = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let movedOn = then != nil && then != win.pid && then != mine
            if let previous, previous.processIdentifier != win.pid, !movedOn {
                // AXFrontmost reports success here but macOS often ignores it, leaving
                // the window's app in front. activate() is what actually hands it back.
                AXUIElementCreateApplication(previous.processIdentifier).set(kAXFrontmostAttribute, kCFBooleanTrue)
                previous.activate()
                for _ in 0..<10 where NSWorkspace.shared.frontmostApplication?.processIdentifier != previous.processIdentifier {
                    usleep(100_000)
                }
            }
            // Replayed as a real keyboard's, his keys go to whatever's in front: his app, or
            // one he clicked meanwhile. Only if the handback failed and ours is still in front
            // do they go to his app's process instead (dropped with no app of his to go back
            // to), so they never land in the borrowed window.
            let held = hold?.release() ?? []
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let stuck = front == win.pid && mine != win.pid
            for e in held {
                if !stuck { e.post(tap: .cghidEventTap) } else if let mine { e.postToPid(mine) }
            }
            // His keys, or an app of his brought forward (before the handback or during it),
            // say he's back.
            let movedSince = front != nil && front != win.pid && front != mine
            presence.borrowEnded(at: Date(), humanBefore: human, backDuring: !held.isEmpty || movedOn || movedSince)
        }
        return try body()
    }

    static func bringForward(_ win: Win) {
        // Setting AXFrontmost through AX works from a background app, where
        // NSRunningApplication.activate is often refused since macOS 14.
        AXUIElementCreateApplication(win.pid).set(kAXFrontmostAttribute, kCFBooleanTrue)
        win.el.set(kAXMainAttribute, kCFBooleanTrue)
        win.el.perform(kAXRaiseAction)
    }

    // The app whose window is on top at a point on screen.
    static func owner(at p: CGPoint) -> pid_t? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) == .success,
              let hit else { return nil }
        return hit.pid
    }

    static func drag(from a: CGPoint, to b: CGPoint) {
        let saved = CGEvent(source: nil)?.location
        let src = CGEventSource(stateID: .hidSystemState)
        func post(_ type: CGEventType, _ p: CGPoint) {
            guard let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: .left) else { return }
            e.clearModifiers()  // a stale held cmd from the source would make this a cmd-drag, a move instead of a copy
            if type != .mouseMoved { e.setIntegerValueField(.mouseEventClickState, value: 1) }
            e.post(tap: .cghidEventTap)
        }
        post(.mouseMoved, a)
        usleep(80_000)
        post(.leftMouseDown, a)
        usleep(150_000)
        // Lots of small steps: Finder and friends only start a drag once the
        // pointer has moved a little with the button held, and a jump looks like a click.
        let steps = 30
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            post(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            usleep(16_000)
        }
        usleep(200_000)
        post(.leftMouseUp, b)
        if let saved {
            usleep(100_000)
            CGWarpMouseCursorPosition(saved)
        }
    }

    // An element scrolled out of its list still reports a frame, just one off past the
    // edge of the window (or of every display). A click there lands on whatever is on
    // screen instead: System Settings' sidebar, say. So scroll it in first.
    static func reveal(_ el: AXUIElement, in win: Win) {
        if shown(el, in: win) { return }
        defer { settle(el) }
        // Exact where offered, but SwiftUI (System Settings) says unsupported.
        if el.perform("AXScrollToVisible") == .success {
            settle(el)
            if shown(el, in: win) { return }
        }
        // Otherwise move each scroll area it's in, innermost first, until it's inside.
        for area in scrollAreas(around: el) {
            // The bar where there is one. SwiftUI glides to the new spot, so wait for the
            // element to stop before judging, and try again from where it landed.
            if area.element(kAXVerticalScrollBarAttribute) != nil || area.element(kAXHorizontalScrollBarAttribute) != nil {
                for _ in 0..<3 where !inside(el, area) {
                    centre(el, in: area, vertical: true)
                    centre(el, in: area, vertical: false)
                    settle(el)
                }
                continue
            }
            // Page actions only where there's no bar: SwiftUI answers a page down by
            // jumping to the top.
            for _ in 0..<40 {
                guard let f = el.frame, let a = area.frame else { break }
                let action: String
                if f.midY > a.maxY { action = "AXScrollDownByPage" }
                else if f.midY < a.minY { action = "AXScrollUpByPage" }
                else if f.midX > a.maxX { action = "AXScrollRightByPage" }
                else if f.midX < a.minX { action = "AXScrollLeftByPage" }
                else { break }
                guard area.perform(action) == .success else { break }
                usleep(120_000)
                if el.frame == f { break }  // Didn't move, so it won't.
            }
        }
    }

    private static func inside(_ el: AXUIElement, _ area: AXUIElement) -> Bool {
        guard let f = el.frame, let a = area.frame else { return false }
        return a.contains(CGPoint(x: f.midX, y: f.midY))
    }

    // Sets the scroll bar so the element sits in the middle of the area. A bar's value runs
    // 0 to 1 over the scrollable distance, the content's length less the visible length.
    // System Settings' SwiftUI lists refuse the page actions but take this.
    private static func centre(_ el: AXUIElement, in area: AXUIElement, vertical: Bool) {
        guard let f = el.frame, let a = area.frame,
              vertical ? (f.midY < a.minY || f.midY > a.maxY) : (f.midX < a.minX || f.midX > a.maxX),
              let bar = area.element(vertical ? kAXVerticalScrollBarAttribute : kAXHorizontalScrollBarAttribute),
              let now = (bar.attr(kAXValueAttribute) as? NSNumber)?.doubleValue,
              let range = scrollRange(area, vertical: vertical)?.range else { return }
        let off = vertical ? f.midY - a.midY : f.midX - a.midX
        bar.set(kAXValueAttribute, NSNumber(value: min(1, max(0, now + Double(off) / range))))
        usleep(150_000)
    }

    // How much shows and how far there is to scroll, in points. A scroll bar's value
    // covers just the second.
    static func scrollRange(_ area: AXUIElement, vertical: Bool) -> (visible: Double, range: Double)? {
        guard let a = area.frame else { return nil }
        var content = CGSize.zero
        if let v = area.attr("AXContentSize"), CFGetTypeID(v) == AXValueGetTypeID() {
            AXValueGetValue(v as! AXValue, .cgSize, &content)
        } else {
            content = area.elements(kAXChildrenAttribute).compactMap(\.frame).reduce(CGRect.null) { $0.union($1) }.size
        }
        let visible = Double(vertical ? a.height : a.width)
        let range = Double(vertical ? content.height : content.width) - visible
        return range > 0 ? (visible, range) : nil
    }

    // Lists animate when scrolled. Some (SwiftUI) report frames mid-glide; others
    // (Finder) report the end straight away but swallow a click until the glide's done.
    private static func settle(_ el: AXUIElement) {
        defer { usleep(350_000) }
        var last = el.frame
        for _ in 0..<10 {
            usleep(100_000)
            let now = el.frame
            if now == last { return }
            last = now
        }
    }

    private static func scrollAreas(around el: AXUIElement) -> [AXUIElement] {
        var out: [AXUIElement] = [], n = el.element(kAXParentAttribute)
        while let p = n, out.count < 10 {
            let role = p.string(kAXRoleAttribute)
            if role == "AXWindow" { break }
            if role == "AXScrollArea" { out.append(p) }
            n = p.element(kAXParentAttribute)
        }
        return out
    }

    // Whether the element's middle is inside its window, every scroll area it's in, and
    // a display. AX frames and CGDisplayBounds share one top-left space across displays.
    static func shown(_ el: AXUIElement, in win: Win) -> Bool {
        guard let f = el.frame, f.width > 0, f.height > 0 else { return false }
        let p = CGPoint(x: f.midX, y: f.midY)
        if let w = win.el.frame, !w.contains(p) { return false }
        for a in scrollAreas(around: el) {
            if let r = a.frame, !r.contains(p) { return false }
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        return ids.prefix(Int(n)).contains { CGDisplayBounds($0).contains(p) }
    }

    // True when what's on top at a point is the element, something inside it, or one of
    // its containers (some controls don't hit-test themselves, so their group answers).
    // Same app isn't enough: a stale frame once clicked System Settings' own sidebar.
    static func lands(on el: AXUIElement, hit: AXUIElement) -> Bool {
        func chain(_ start: AXUIElement) -> [AXUIElement] {
            var out: [AXUIElement] = [], n: AXUIElement? = start
            while let x = n, out.count < 30, x.string(kAXRoleAttribute) != "AXWindow" {
                out.append(x)
                n = x.element(kAXParentAttribute)
            }
            return out
        }
        return chain(hit).contains { CFEqual($0, el) } || chain(el).contains { CFEqual($0, hit) }
    }

    // A click sent to the window's own process, so Mike's pointer doesn't move and the
    // window stays where it is, behind his. Plain CGEvent.postToPid clicks get dropped
    // (Finder ignored them); what makes AppKit take one is naming the window in fields
    // 91, 92 and 51, giving the point inside it with the private CGEventSetWindowLocation,
    // and posting through SkyLight, as Warp, cua and agent-desktop do. Native hover can't be
    // done this way: tracking areas follow the real cursor, not posted moves.
    static func post(click el: AXUIElement, in win: Win, double: Bool, right: Bool = false) throws {
        reveal(el, in: win)
        guard let f = el.frame, f.width > 0, f.height > 0, let w = win.el.frame else { throw CubError("Can't tell where that is in its window.") }
        guard shown(el, in: win) else {
            throw CubError("That's scrolled out of view and wouldn't scroll in, so a click would land on something else. Not clicking.")
        }
        let p = CGPoint(x: f.midX, y: f.midY)
        // Other apps' windows on top don't matter, as the click goes straight to this one,
        // but something of its own over the spot (a popover, an overlay) would catch it.
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(win.pid), Float(p.x), Float(p.y), &hit) == .success,
           let hit, hit.pid == win.pid, !lands(on: el, hit: hit) {
            let what = [hit.string(kAXRoleDescriptionAttribute), hit.string(kAXTitleAttribute) ?? hit.string(kAXDescriptionAttribute)]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            throw CubError("Something else is at that spot (\(what.isEmpty ? "another element" : what)), so a click would land there. Not clicking.")
        }
        focusBehind(win)
        post(clickAt: CGPoint(x: p.x - w.minX, y: p.y - w.minY), in: win, double: double, right: right)
    }

    // The same click at a point in the window, for windows with nothing to aim at (iPhone
    // Mirroring draws its whole window itself).
    static func post(clickAt local: CGPoint, in win: Win, double: Bool, right: Bool = false, hold: useconds_t = 10_000) {
        guard let w = win.el.frame else { return }
        let src = CGEventSource(stateID: .privateState)
        send(.mouseMoved, at: local, in: win, frame: w, n: 0, src)
        usleep(15_000)
        for n in 1...(double ? 2 : 1) {
            send(right ? .rightMouseDown : .leftMouseDown, at: local, in: win, frame: w, n: Int64(n), src)
            usleep(hold)
            send(right ? .rightMouseUp : .leftMouseUp, at: local, in: win, frame: w, n: Int64(n), src)
            usleep(30_000)
        }
    }

    // A press, a drag in small steps and a release, all sent to the window like a click.
    // iPhone Mirroring needs the press held a moment before the drag: without the pause
    // the drag was dropped and the phone saw only a tap. Started on a home-screen icon,
    // a drag picks the icon up and the home screen goes into editing, so agents are told
    // to start on an empty spot.
    static func post(swipeFrom a: CGPoint, to b: CGPoint, in win: Win) {
        guard let w = win.el.frame else { return }
        let src = CGEventSource(stateID: .privateState)
        send(.mouseMoved, at: a, in: win, frame: w, n: 0, src)
        usleep(15_000)
        send(.leftMouseDown, at: a, in: win, frame: w, n: 1, src)
        usleep(60_000)
        var last = a
        for p in swipeSteps(from: a, to: b) {
            send(.leftMouseDragged, at: p, in: win, frame: w, n: 1, src, delta: CGPoint(x: p.x - last.x, y: p.y - last.y))
            last = p
            usleep(12_000)
        }
        usleep(40_000)
        send(.leftMouseUp, at: b, in: win, frame: w, n: 1, src)
    }

    // A mouse-wheel scroll at a point in the window, sent to its process like a posted
    // click, so Mike's pointer stays put. cua-driver's recipe: a mouse move there first,
    // since a window in the background still thinks the pointer is where it last saw it
    // and would scroll whatever's under that, then each wheel event stamped with the
    // window and point and the pid (field 40), and posted both through SkyLight and
    // plainly, as each reaches apps the other doesn't. Nothing reads back whether it
    // scrolled, so callers check.
    static func post(wheel lines: Int32, at local: CGPoint, in win: Win) {
        guard let w = win.el.frame else { return }
        send(.mouseMoved, at: local, in: win, frame: w, n: 0, CGEventSource(stateID: .hidSystemState))
        usleep(15_000)
        for n in Wheel.bursts(lines) {
            guard let e = CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .hidSystemState), units: .line,
                                  wheelCount: 2, wheel1: n, wheel2: 0, wheel3: 0) else { return }
            e.clearModifiers()  // a stale held cmd or ctrl from the source turns scrolling into zooming
            e.location = CGPoint(x: w.minX + local.x, y: w.minY + local.y)
            let id = Int64(win.id)
            e.setIntegerValueField(CGEventField(rawValue: 51)!, value: id)
            e.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: id)
            e.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: id)
            e.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(win.pid))
            setWindowLocation?(e, local)
            skyPost?(win.pid, e)
            e.postToPid(win.pid)
            usleep(30_000)
        }
    }

    // How far the phone moves for one posted wheel burst (see Commands.scroll), measured
    // in its mirror window on 3 Nov 2026: 30 to 45 points, whatever the burst's size.
    static let flickPoints: CGFloat = 30

    // Quick enough to read as a swipe rather than a slow drag, in steps small enough that
    // it doesn't look like a jump.
    private static func swipeSteps(from a: CGPoint, to b: CGPoint) -> [CGPoint] {
        let steps = 20
        return (1...steps).map { i in
            let t = CGFloat(i) / CGFloat(steps)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
    }

    // A point in the window as it is now: checked against an earlier frame, it may have
    // shrunk since, and an event past its edge goes to whatever's there.
    private static func inside(_ local: CGPoint, _ w: CGRect) -> CGPoint {
        CGPoint(x: min(max(local.x, 0), max(0, w.width - 0.5)), y: min(max(local.y, 0), max(0, w.height - 0.5)))
    }

    private static func send(_ type: CGEventType, at local: CGPoint, in win: Win, frame: CGRect, n: Int64, _ src: CGEventSource?, delta: CGPoint = .zero) {
        // The frame now, just before the event, not as it was before the pauses between them.
        let w = win.el.frame ?? frame
        let local = inside(local, w)
        let p = CGPoint(x: w.minX + local.x, y: w.minY + local.y)
        let button: CGMouseButton = type == .rightMouseDown || type == .rightMouseUp ? .right : .left
        guard let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        e.clearModifiers()  // see KeyEvent: a stale held cmd from the source would make this a cmd-click
        e.setIntegerValueField(.mouseEventClickState, value: n)
        e.setIntegerValueField(.mouseEventSubtype, value: 3)  // NSEventSubtypeTouch, so it isn't read as a tablet
        e.setDoubleValueField(.mouseEventPressure, value: [.leftMouseUp, .rightMouseUp, .mouseMoved].contains(type) ? 0 : 1)
        // A real drag says how far it moved since the last event; posted ones say nothing
        // unless told.
        e.setDoubleValueField(.mouseEventDeltaX, value: delta.x)
        e.setDoubleValueField(.mouseEventDeltaY, value: delta.y)
        let id = Int64(win.id)
        e.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: id)
        e.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: id)
        e.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(win.pid))
        e.setIntegerValueField(CGEventField(rawValue: 51)!, value: id)
        setWindowLocation?(e, local)
        // SkyLight's own post reaches text views (TextEdit) that CGEvent.postToPid's doesn't.
        if let skyPost { skyPost(win.pid, e) } else { e.postToPid(win.pid) }
    }

    // iPhone Mirroring doesn't pass keys on to the phone until it's had a click since it
    // opened: cmd+3 then typing "Pebble" left Search empty, and the same keys landed once
    // anything had been tapped. A click on the strip above the phone (the window's hidden
    // title bar, which the phone never sees) wakes it up without touching anything on the
    // phone, so keys for the mirror always go after one.
    static func wakeKeys(_ win: Win) {
        guard let w = win.el.frame else { return }
        let src = CGEventSource(stateID: .privateState)
        let top = CGPoint(x: w.width / 2, y: 8)
        send(.leftMouseDown, at: top, in: win, frame: w, n: 1, src)
        usleep(40_000)
        send(.leftMouseUp, at: top, in: win, frame: w, n: 1, src)
        usleep(60_000)
    }

    // Tells an app its window is focused without making it the front app, so Mike keeps his
    // pointer, keyboard and front window. iPhone Mirroring's own buttons take a posted click
    // without this, but it only passes clicks on to the phone while it thinks it has focus.
    // The window server's own record, as yabai sends to focus without raising.
    static func focusBehind(_ win: Win) {
        var psn = ProcessSerialNumber()
        guard let postRecord, let processSerial, processSerial(win.pid, &psn) == 0 else { return }
        var record = [UInt8](repeating: 0, count: 0xf8)
        record[0x04] = 0xf8
        record[0x08] = 0x0d
        record[0x8a] = 0x01
        withUnsafeBytes(of: UInt32(win.id)) { record.replaceSubrange(0x3c..<0x40, with: $0) }
        _ = postRecord(&psn, record)
        usleep(60_000)
    }

    private typealias PostRecord = @convention(c) (UnsafePointer<ProcessSerialNumber>, UnsafePointer<UInt8>) -> Int32
    private typealias ProcessSerial = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> Int32
    private static let postRecord = dlsym(dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW), "SLPSPostEventRecordTo")
        .map { unsafeBitCast($0, to: PostRecord.self) }
    // Gone from Swift's headers, though not from the system.
    private static let processSerial = dlsym(dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW), "GetProcessForPID")
        .map { unsafeBitCast($0, to: ProcessSerial.self) }

    private typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
    private typealias PostToPid = @convention(c) (pid_t, CGEvent) -> Void
    // Private, so looked up at run time: a macOS that drops them makes clicks miss rather
    // than ComputerCub fail to start.
    private static let skyLight: Void = { dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY); return () }()
    private static func symbol<T>(_ name: String, as: T.Type) -> T? {
        _ = skyLight
        return dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }
    }
    private static let setWindowLocation = symbol("CGEventSetWindowLocation", as: SetWindowLocation.self)
    private static let skyPost = symbol("SLEventPostToPid", as: PostToPid.self)

    static func click(_ el: AXUIElement, in win: Win, double: Bool) throws {
        bringForward(win)
        usleep(300_000)
        reveal(el, in: win)
        // Read the frame now, not before: raising and scrolling both move things.
        guard let f = el.frame, f.width > 0, f.height > 0 else { throw CubError("Can't tell where that is on screen.") }
        guard shown(el, in: win) else {
            throw CubError("That's scrolled out of view and wouldn't scroll in, so a click would land on something else. Not clicking.")
        }
        let p = CGPoint(x: f.midX, y: f.midY)
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) == .success,
           let hit, !lands(on: el, hit: hit) {
            if hit.pid != win.pid {
                let other = NSRunningApplication(processIdentifier: hit.pid)?.localizedName ?? "another app"
                throw CubError("\(other) is on top of that spot, so a click would land there. Not clicking.")
            }
            let what = [hit.string(kAXRoleDescriptionAttribute), hit.string(kAXTitleAttribute) ?? hit.string(kAXDescriptionAttribute)]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            throw CubError("Something else is at that spot (\(what.isEmpty ? "another element" : what)), so a click would land there. Not clicking.")
        }
        realClick(at: p, double: double)
    }

    // Takes Mike's pointer, so it's the last resort: comes forward just for this, checks
    // nothing else is over the spot, and hands his app back.
    static func click(at local: CGPoint, in win: Win, double: Bool) throws {
        try inFront(win) {
            let p = try onScreen(local, in: win)
            guard realClick(at: p, double: double, hold: positionHold, stillThere: { win.el.frame?.contains(p) == true }) else {
                throw CubError("The window moved or changed size just as it was clicked, so it wasn't. Take a new shot.")
            }
        }
    }

    // How long a click at a position stays pressed. iPhone Mirroring passes it on to the phone
    // as a touch, and a shorter press can go unnoticed.
    static let positionHold: useconds_t = 150_000

    static func swipe(from a: CGPoint, to b: CGPoint, in win: Win) throws {
        try inFront(win) {
            drag(from: try onScreen(a, in: win), to: try onScreen(b, in: win))
        }
    }

    // How far one wheel line moves the phone, measured in its mirror window.
    static let pointsPerLine: CGFloat = 9

    // A mouse-wheel scroll over a point in the window, with the real pointer. For iPhone
    // Mirroring, where a drag doesn't scroll a list (iOS treats a pointer drag as a
    // drag, as on an iPad) and the mirror ignores wheel events unless the pointer is
    // really over its window: posted ones, and real ones with the window behind
    // another, did nothing, as did Page Down and the arrow keys. Negative lines scroll
    // down. The window comes forward and the pointer goes back where it was.
    static func scroll(at local: CGPoint, lines: Int32, in win: Win) throws {
        try inFront(win) {
            let p = try onScreen(local, in: win)
            let saved = CGEvent(source: nil)?.location
            // Two moves, a moment apart: with just one, and the wheel straight after, the
            // mirror sometimes hadn't noticed the pointer arrive and dropped the scroll.
            for q in [CGPoint(x: p.x + 1, y: p.y), p] {
                movePointer(to: q)
                usleep(150_000)
            }
            for n in Wheel.bursts(lines) {
                let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: n, wheel2: 0, wheel3: 0)
                e?.clearModifiers()  // a stale held ctrl would make this a screen zoom (see KeyEvent)
                e?.location = p
                e?.post(tap: .cghidEventTap)
                usleep(30_000)
            }
            usleep(300_000)
            // Back where Mike left it, unless he's moved it himself meanwhile. A real move
            // rather than a warp, which sends no events, so the mirror sees the pointer leave.
            if let saved, let now = CGEvent(source: nil)?.location, hypot(now.x - p.x, now.y - p.y) < 2 {
                movePointer(to: saved)
            }
        }
    }

    private static func onScreen(_ local: CGPoint, in win: Win) throws -> CGPoint {
        guard let w = win.el.frame else { throw CubError("Can't tell where that window is on screen.") }
        let local = inside(local, w)
        let p = CGPoint(x: w.minX + local.x, y: w.minY + local.y)
        if let other = owner(at: p), other != win.pid {
            let name = NSRunningApplication(processIdentifier: other)?.localizedName ?? "another app"
            throw CubError("\(name) is on top of that spot, so it would land there. Not doing it.")
        }
        return p
    }

    // Moves Mike's pointer, with no stale held modifier from the window server (see KeyEvent).
    private static func movePointer(to p: CGPoint) {
        let e = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)
        e?.clearModifiers()
        e?.post(tap: .cghidEventTap)
    }

    // False, with no click, if `stillThere` says the spot has gone from under the pointer
    // in the pause after moving it (the window shrank or moved).
    @discardableResult
    private static func realClick(at p: CGPoint, double: Bool, hold: useconds_t = 20_000, stillThere: () -> Bool = { true }) -> Bool {
        // Inside inFront, its record, made after this one, stands; click <ref> --pointer
        // calls this on its own.
        let human = humanNow()
        defer { presence.borrowEnded(at: Date(), humanBefore: human) }
        let saved = CGEvent(source: nil)?.location
        movePointer(to: p)
        usleep(40_000)
        guard stillThere() else {
            if let saved { CGWarpMouseCursorPosition(saved) }
            return false
        }
        for n in 1...(double ? 2 : 1) {
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left) else { continue }
                e.clearModifiers()  // a nil source inherits held modifiers too, stale ones included (see KeyEvent)
                e.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                e.post(tap: .cghidEventTap)
                usleep(type == .leftMouseDown ? hold : 20_000)
            }
        }
        // Put the pointer back where Mike left it.
        if let saved {
            usleep(60_000)
            CGWarpMouseCursorPosition(saved)
        }
        return true
    }
}

// Holds the keyboard's events for a moment, so Mike's typing doesn't land in a window
// ComputerCub has borrowed. Only events from elsewhere are held (his keyboard, his
// dictation app); ComputerCub's own keys pass. The tap gives up after 5 s whatever
// happens, and if macOS disables it, keys just flow as normal.
final class KeyHold {
    private var tap: CFMachPort?
    private var loop: CFRunLoop?
    private var held: [CGEvent] = []
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)

    static func start() -> KeyHold? {
        let h = KeyHold()
        Thread { h.run() }.start()
        h.ready.wait()
        return h.tap == nil ? nil : h
    }

    private func run() {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                callback: { _, type, e, refcon in
                                    Unmanaged<KeyHold>.fromOpaque(refcon!).takeUnretainedValue().handle(type, e)
                                }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { ready.signal(); return }
        loop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(loop, CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        ready.signal()
        CFRunLoopRunInMode(.defaultMode, 5, false)
        stopTap()
    }

    private func handle(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        guard type == .keyDown || type == .keyUp || type == .flagsChanged,
              e.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()),
              let copy = e.copy() else { return Unmanaged.passUnretained(e) }
        lock.lock()
        held.append(copy)
        lock.unlock()
        return nil
    }

    private func stopTap() {
        lock.lock()
        defer { lock.unlock() }
        guard let t = tap else { return }
        CGEvent.tapEnable(tap: t, enable: false)
        CFMachPortInvalidate(t)
        tap = nil
    }

    // Lets the keyboard go and hands back what was typed meanwhile, to post again.
    func release() -> [CGEvent] {
        stopTap()
        if let loop { CFRunLoopStop(loop) }
        lock.lock()
        defer { lock.unlock() }
        let out = held
        held = []
        return out
    }
}
