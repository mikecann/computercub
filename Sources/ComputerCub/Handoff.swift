import AppKit
import ComputerCubCore

// The first name of whoever is signed in to the Mac: "Over to you, Mike".
let userName = NSFullUserName().split(separator: " ").first.map(String.init) ?? "you"

// "Over to you": a small floating panel on the window that needs Mike (a sign-in, a
// passkey, a 2FA code, anything that's his), with a Done button. The agent can wait on
// it, then carries on with a diff of what changed while he was in there.
final class Handoffs: NSObject {
    static let shared = Handoffs()

    // Behind the lock.
    private var ledger = HandoffLedger<CGWindowID, pid_t?>()
    private let lock = NSLock()
    // Main thread only. Each window's panel, and the request it's for.
    private var panels: [CGWindowID: (request: Int, panel: NSPanel)] = [:]

    // Any thread. What a handoff should do, and the request to wait on: see HandoffLedger.
    func ask(window id: CGWindowID, session: pid_t?, message: String) -> (step: HandoffLedger<CGWindowID, pid_t?>.Step, request: Int) {
        lock.lock()
        defer { lock.unlock() }
        let (step, request) = ledger.ask(id, session: session, message: message, now: Date())
        return (step, request)
    }

    // Any thread. Whether this session's `message` was done (in a window that may since
    // have closed) and it hasn't heard; now it has.
    func claimDone(session: pid_t?, message: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return ledger.claim(session: session, message: message, now: Date()) != nil
    }

    // Any thread. Whether request `request` is still waiting for him.
    func pending(window id: CGWindowID, request: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return ledger.pending(id, id: request)
    }

    // Main thread only. The panel for a request ask said to show, or the one already up.
    // Not once it's done: Mike may click Done between an agent's ask and this, and a
    // panel put back then would answer for whatever was asked next.
    func show(window id: CGWindowID, request: Int, message: String, near frame: CGRect?) {
        lock.lock()
        let pending = ledger.pending(id, id: request)
        lock.unlock()
        guard pending else { return }
        if let up = panels[id], up.request == request {
            up.panel.orderFrontRegardless()
            return
        }
        panels.removeValue(forKey: id)?.panel.close()

        let title = NSTextField(labelWithString: "Over to you, \(userName)")
        title.font = .boldSystemFont(ofSize: 15)
        let body = NSTextField(wrappingLabelWithString: message)
        body.preferredMaxLayoutWidth = 300
        let button = NSButton(title: "Done", target: self, action: #selector(done(_:)))
        button.bezelStyle = .push
        button.keyEquivalent = "\r"
        button.tag = request
        let stack = NSStackView(views: [title, body, button])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
        let size = stack.fittingSize

        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.titled, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "ComputerCub"
        panel.contentView = stack
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Bottom right of the window, where it's least likely to cover a sign-in form.
        if let frame, let primary = NSScreen.screens.first {
            let outer = panel.frame.size
            let x = frame.maxX - outer.width - 24
            let y = primary.frame.height - frame.maxY + 24
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            panel.center()
        }
        panel.orderFrontRegardless()
        NSSound(named: "Glass")?.play()

        panels[id] = (request, panel)
    }

    @objc private func done(_ sender: NSButton) {
        let request = sender.tag
        guard let id = panels.first(where: { $0.value.request == request })?.key else {
            sender.window?.close()
            return
        }
        lock.lock()
        ledger.done(id, id: request, now: Date())
        lock.unlock()
        panels.removeValue(forKey: id)?.panel.close()
    }

    // Any thread but main. True once Mike clicks Done on that request. False at the
    // timeout, or once the agent asking has gone (`gone`): it can't hear the Done then,
    // so it's left for its retry rather than marked heard.
    func wait(window id: CGWindowID, request: Int, timeout: TimeInterval, gone: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while true {
            if gone() { return false }
            lock.lock()
            let finished = ledger.finished(id, id: request)
            lock.unlock()
            if finished { return true }
            // Checked once more after the last sleep, so a Done during it counts.
            let left = end.timeIntervalSinceNow
            if left <= 0 { return false }
            usleep(useconds_t(min(left, 0.25) * 1_000_000))
        }
    }
}
