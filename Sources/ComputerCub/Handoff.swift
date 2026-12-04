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

    // Any thread. See HandoffLedger.
    func ask(window id: CGWindowID, session: pid_t?, target: String, message: String) -> (step: HandoffLedger<CGWindowID, pid_t?>.Step, request: Int) {
        locked { let (step, id) = $0.ask(id, session: session, target: target, message: message, now: Date()); return (step, id) }
    }

    func claim(session: pid_t?, target: String, message: String) -> (request: Int, window: CGWindowID)? {
        locked { $0.claim(session: session, target: target, message: message, now: Date()).map { ($0.id, $0.window) } }
    }

    func heard(_ request: Int, session: pid_t?, target: String) {
        locked { $0.heard(request, session: session, target: target) }
    }

    func pending(window id: CGWindowID, request: Int) -> Bool {
        locked { $0.pending(id, id: request) }
    }

    private func locked<T>(_ body: (inout HandoffLedger<CGWindowID, pid_t?>) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&ledger)
    }

    // Main thread only. The panel for a request ask said to show, or the one already up.
    // Not once it's done: Mike may click Done between an agent's ask and this, and a
    // panel put back then would answer for whatever was asked next.
    func show(window id: CGWindowID, request: Int, message: String, near frame: CGRect?) {
        guard pending(window: id, request: request) else { return }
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
        locked { $0.done(id, id: request, now: Date()) }
        panels.removeValue(forKey: id)?.panel.close()
    }

    // Any thread but main. True once Mike clicks Done on that request; false at the
    // timeout, or once the caller's `gone`, rather than keep a thread waiting for nobody.
    func wait(window id: CGWindowID, request: Int, timeout: TimeInterval, gone: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while true {
            if gone() { return false }
            if !pending(window: id, request: request) { return true }
            // Checked once more after the last sleep, so a Done during it counts.
            let left = end.timeIntervalSinceNow
            if left <= 0 { return false }
            usleep(useconds_t(min(left, 0.25) * 1_000_000))
        }
    }
}
