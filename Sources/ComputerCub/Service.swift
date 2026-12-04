import AppKit
import ApplicationServices
import ComputerCubCore

// macOS gives Accessibility and Screen Recording to the "responsible" process. A bare CLI
// run by an agent counts as part of whatever started it (Threadbear Runner, Terminal),
// so the grants would go to the wrong app. Instead the CLI hands each command to
// ComputerCub.app over a Unix socket, the way BrowserBear hands them to its service, and ComputerCub.app
// holds the grants under Mike's code signature.
// NSApplication holds its delegate weakly, so it lives here.
private let appDelegate = AppDelegate()

enum Service {
    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = appDelegate
        // Rather than firing macOS's prompts at launch, the setup window shows what's
        // missing and asks for each one from its own button.
        DispatchQueue.main.async { SetupWindowController.shared.showIfNeeded() }
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 2.0)
        Shot.sweep()
        do {
            try listen()
        } catch {
            FileHandle.standardError.write("computercub: \(error)\n".data(using: .utf8)!)
            exit(1)
        }
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Commands.shared.tick()
            Shot.sweep()
        }
        app.run()
        exit(0)
    }

    private static func listen() throws {
        try FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Only a socket nobody answers on is ours to take (SocketClaim). A second `serve` (the
        // README's old dev steps ran the debug build without COMPUTERCUB_HOME) unlinked the
        // live one and took over, then quit, leaving the installed app running but
        // unreachable, so every client failed to start another. A restart can race the old
        // copy on its way out (Client.restart waits for it to go; Setup's Restart only sleeps
        // a second), so it gets half a second.
        // Probing and taking aren't one step, so two starting at once could both find no
        // one answering, and the later one unlink the earlier one's socket. A lock held
        // for the service's life makes them take turns; a copy on its way out (a restart)
        // gets a couple of seconds to let go.
        let lock = open(Paths.socket + ".lock", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        var held = false
        for _ in 0..<20 where lock >= 0 {
            if flock(lock, LOCK_EX | LOCK_NB) == 0 { held = true; break }
            usleep(100_000)
        }
        guard held else {
            throw CubError("Another ComputerCub is already serving \(Paths.socket), so this one isn't taking it over. Give this one its own folder with COMPUTERCUB_HOME (see AGENTS.md), or stop that one first.")
        }
        let free = SocketClaim.mayTake(answers: {
            let fd = Client.connect()
            if fd >= 0 { close(fd) }
            return fd >= 0
        }, pause: { _ = usleep(100_000) })
        guard free else {
            throw CubError("Another ComputerCub is already serving \(Paths.socket), so this one isn't taking it over. Give this one its own folder with COMPUTERCUB_HOME (see AGENTS.md), or stop that one first.")
        }
        guard var addr = sockaddr_un(path: Paths.socket) else {
            throw CubError("\(Paths.socket) is longer than a Unix socket path can be (103 bytes). Use a shorter COMPUTERCUB_HOME.")
        }
        unlink(Paths.socket)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw CubError("Couldn't make a socket.") }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0 else { throw CubError("Couldn't listen on \(Paths.socket): \(String(cString: strerror(errno)))") }
        // Only Mike's own processes can drive his Mac through this.
        chmod(Paths.socket, 0o600)
        Darwin.listen(fd, 16)
        Thread.detachNewThread {
            while true {
                let c = accept(fd, nil, nil)
                if c < 0 {
                    // Out of file descriptors: retrying at once would spin a core until one frees.
                    if errno == EMFILE || errno == ENFILE { usleep(100_000) }
                    continue
                }
                Thread.detachNewThread { serve(c) }
            }
        }
    }

    private static func serve(_ c: Int32) {
        defer { close(c) }
        var on: Int32 = 1
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // Clients send their one line straight away; one that never does (an `nc -U` left
        // open) would otherwise hold this thread and its descriptor for good.
        guard let line = Wire.readLine(c, seconds: 30),
              let req = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let args = req["args"] as? [String] else { return }
        // This CLI says when it has the reply ("ack"): a reply written into the socket's
        // buffer can still die with a client killed before it reads it. For other clients,
        // the write going through is the best sign there is.
        let acks = req["ack"] as? Bool == true
        let hooks = AfterReply(fd: c, acks: acks)
        Thread.current.threadDictionary[AfterReply.key] = hooks
        let reply = Commands.shared.run(args, agent: req["agent"] as? String, session: (req["session"] as? NSNumber)?.int32Value)
        guard Wire.send(c, ["ok": reply.ok, "out": reply.out, "restart": reply.restart]) else { return }
        if !acks || Wire.readLine(c, most: 64, seconds: 10) != nil { hooks.run() }
    }

    // Runs `then` once this request's reply has reached its caller, or now outside a
    // socket request. Not if the caller has gone by then: what the reply says (a handoff
    // done) isn't taken as known.
    static func afterReply(_ then: @escaping () -> Void) {
        guard let hooks = Thread.current.threadDictionary[AfterReply.key] as? AfterReply else { return then() }
        hooks.list.append(then)
    }

    // Whether this request's caller has hung up (its runner gave up on a long wait), so
    // waiting on is for nobody. Only for a client that acknowledges: it sends nothing
    // more until it has the reply, so anything to read before then is the end.
    static func callerGone() -> Bool {
        guard let hooks = Thread.current.threadDictionary[AfterReply.key] as? AfterReply, hooks.acks else { return false }
        var p = pollfd(fd: hooks.fd, events: Int16(POLLIN), revents: 0)
        return poll(&p, 1, 0) > 0
    }

    private final class AfterReply {
        static let key = "computercub.afterReply"
        let fd: Int32, acks: Bool
        var list: [() -> Void] = []
        init(fd: Int32, acks: Bool) { (self.fd, self.acks) = (fd, acks) }
        func run() { list.forEach { $0() } }
    }
}

enum Client {
    static func run(_ arguments: [String]) -> Int32 {
        let request = ClientArguments(arguments)
        let args = request.command
        if args.isEmpty || ["help", "-h", "--help"].contains(args[0]) {
            print(helpText)
            return 0
        }
        guard let reply = ClientSession.run(
            request, isPrivate: Paths.isDev, app: appBundle(), call: call,
            local: { args in
                let me = Agent.caller()
                return Commands.shared.run(args, agent: me?.name, session: me?.pid)
            }, restart: restart
        ) else { return 1 }
        return finish(reply)
    }

    // Sends one command to ComputerCub.app, starting the app if it isn't running. With no
    // app, only to a service that's already up.
    private static func call(_ args: [String], app: URL?) -> Reply? {
        var fd = connect()
        if fd < 0 && (app == nil || Paths.isDev) {
            FileHandle.standardError.write("computercub: couldn't connect to private service at \(Paths.socket). Stop and check the owned server; do not launch a replacement.\n".data(using: .utf8)!)
            return nil
        }
        // Nothing to stop: starting the app just to quit it flashed it up, setup window and all.
        if fd < 0, args.first == "quit" {
            if nothingThere { return Reply(ok: true, out: "ComputerCub isn't running.") }
            return Reply(ok: false, out: "Couldn't reach ComputerCub to stop it: \(String(cString: strerror(lastConnectError))).")
        }
        if fd < 0, let app {
            // `open` starts it through LaunchServices, so it's its own responsible process.
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            p.arguments = ["-g", "-a", app.path, "--args", "serve"]
            try? p.run()
            p.waitUntilExit()
            for _ in 0..<80 where fd < 0 {
                usleep(100_000)
                fd = connect()
            }
        }
        guard fd >= 0 else {
            FileHandle.standardError.write("computercub: couldn't start \(app?.path ?? "ComputerCub")\n".data(using: .utf8)!)
            return nil
        }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var req: [String: Any] = ["args": args, "ack": true]
        req["session"] = Int(Agent.session())
        if let me = Agent.caller() { req["agent"] = me.name }
        Wire.send(fd, req)
        let line = Wire.readLine(fd, most: nil, seconds: nil)
        if line != nil { Wire.send(fd, ["ack": true]) }
        guard let line, let reply = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            // Almost always the app being stopped mid-command, by a reinstall or `computercub quit`.
            let message = Paths.isDev
                ? "no valid reply from the private service at \(Paths.socket). The command's outcome is unknown; stop, do not retry or replace the service."
                : "no answer from ComputerCub.app; it stopped before replying (a reinstall or `computercub quit` does that). The command may or may not have happened: snap to see, then retry."
            FileHandle.standardError.write("computercub: \(message)\n".data(using: .utf8)!)
            return nil
        }
        return Reply(ok: reply["ok"] as? Bool ?? false, out: reply["out"] as? String ?? "", restart: !Paths.isDev && (reply["restart"] as? Bool ?? false))
    }

    // Stops the running app and waits for it to go, so the next call starts a fresh one.
    // False when it didn't go.
    private static func restart(_ app: URL) -> Bool {
        guard !Paths.isDev else { return false }
        // A quit it couldn't deliver stopped nothing, so there's nothing to wait for.
        if let r = call(["quit"], app: app), !r.ok { return false }
        for _ in 0..<40 {
            let fd = connect()
            if fd < 0 && nothingThere { return true }
            if fd >= 0 { close(fd) }
            usleep(100_000)
        }
        return false
    }

    private static func finish(_ r: Reply) -> Int32 {
        if r.ok {
            print(r.out)
        } else {
            FileHandle.standardError.write("computercub: \(r.out)\n".data(using: .utf8)!)
        }
        return r.ok ? 0 : 1
    }

    // Why the last connect failed (errno).
    private static var lastConnectError: Int32 = 0
    // Whether that was nothing listening, rather than this process failing to ask.
    private static var nothingThere: Bool { [ENOENT, ECONNREFUSED].contains(lastConnectError) }

    // Also Service.listen's check for a live service.
    fileprivate static func connect() -> Int32 {
        lastConnectError = 0
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            lastConnectError = errno
            return -1
        }
        guard var addr = sockaddr_un(path: Paths.socket) else {
            lastConnectError = ENAMETOOLONG
            close(fd)
            return -1
        }
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if r != 0 {
            lastConnectError = errno
            close(fd)
            return -1
        }
        return fd
    }

    // ~/.local/bin/computercub is a link into the bundle; follow it to find ComputerCub.app.
    private static func appBundle() -> URL? {
        var size: UInt32 = 0
        _NSGetExecutablePath(nil, &size)
        var buf = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buf, &size) == 0 else { return nil }
        let exe = URL(fileURLWithPath: String(cString: buf)).resolvingSymlinksInPath()
        let app = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return app.pathExtension == "app" ? app : nil
    }
}

enum Wire {
    // Whether it all went.
    @discardableResult
    static func send(_ fd: Int32, _ obj: [String: Any]) -> Bool {
        guard var data = try? JSONSerialization.data(withJSONObject: obj) else { return false }
        data.append(0x0a)
        return data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress! + off, raw.count - off)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return false }
                off += n
            }
            return true
        }
    }

    // One whole line, or nil: without its newline (EOF or the read timeout) a request or
    // reply may be cut short, and a cut one mustn't run or be believed. Nor one that runs
    // past `most` bytes or `seconds`: the read timeout is per read, so a line trickling in
    // could otherwise hold a thread and grow for good. A client reading a reply passes nil
    // for both: a reply is as long as it is, and takes as long as the command does (a
    // handoff's --wait).
    // The time is the system's uptime, which a clock change can't stretch, and each read
    // waits no longer than what's left of it.
    static func readLine(_ fd: Int32, most: Int? = 16 << 20, seconds: TimeInterval? = 120) -> Data? {
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        let end = seconds.map { ProcessInfo.processInfo.systemUptime + $0 }
        while true {
            if let end {
                let left = end - ProcessInfo.processInfo.systemUptime
                guard left > 0 else { return nil }
                var patience = timeval(tv_sec: Int(left), tv_usec: Int32((left - left.rounded(.down)) * 1_000_000))
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
            }
            let n = read(fd, &buf, buf.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 || end.map({ ProcessInfo.processInfo.systemUptime > $0 }) == true { return nil }
            let nl = buf[0..<n].firstIndex(of: 0x0a)
            data.append(contentsOf: buf[0..<(nl ?? n)])
            if let most, data.count > most { return nil }
            if nl != nil { return data }
        }
    }
}

extension sockaddr_un {
    // nil for a path too long to fit, rather than cut short: the cut path was bound, but
    // the full one unlinked and chmodded, and two homes sharing 103 bytes shared a socket.
    init?(path: String) {
        guard path.utf8.count <= 103 else { return nil }
        self.init()
        sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &sun_path) { $0.copyBytes(from: bytes) }
    }
}
