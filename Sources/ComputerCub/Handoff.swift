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
    private var ledger = HandoffLedger<CGWindowID>()
    private let lock = NSLock()
    // Main thread only.
    private var panels: [CGWindowID: NSPanel] = [:]

    // Any thread. What a handoff should do, and the request to wait on: see HandoffLedger.
    func ask(window id: CGWindowID, message: String) -> (step: HandoffLedger<CGWindowID>.Step, request: Int) {
        lock.lock()
        defer { lock.unlock() }
        let (step, request) = ledger.ask(id, message: message, now: Date())
        return (step, request)
    }

    // Main thread only. The panel for a request ask said to show, or the one already up.
    func show(window id: CGWindowID, message: String, near frame: CGRect?) {
        if let up = panels[id] {
            up.orderFrontRegardless()
            return
        }

        let title = NSTextField(labelWithString: "Over to you, \(userName)")
        title.font = .boldSystemFont(ofSize: 15)
        let body = NSTextField(wrappingLabelWithString: message)
        body.preferredMaxLayoutWidth = 300
        let button = NSButton(title: "Done", target: self, action: #selector(done(_:)))
        button.bezelStyle = .push
        button.keyEquivalent = "\r"
        button.tag = Int(id)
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

        panels[id] = panel
    }

    @objc private func done(_ sender: NSButton) {
        let id = CGWindowID(sender.tag)
        lock.lock()
        ledger.done(id, now: Date())
        lock.unlock()
        panels.removeValue(forKey: id)?.close()
    }

    // Any thread but main. True once Mike clicks Done on that request.
    func wait(window id: CGWindowID, request: Int, timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while true {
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
