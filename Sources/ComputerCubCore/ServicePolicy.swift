public struct ServicePolicy {
    public let isPrivate: Bool
    public let allowsSetup: Bool
    public var allowsRestart: Bool { !isPrivate }

    public init(environment: [String: String]) {
        // Privacy and lifecycle rules must survive detached or symlinked executables.
        isPrivate = environment["COMPUTERCUB_HOME"] != nil
        allowsSetup = !isPrivate || environment["COMPUTERCUB_DEV_SETUP"] == "1"
    }
}

// Whether a starting service may take its socket: only when nothing answers on it. Until
// 1 Dec 2026 it always did, so a second `serve` cut every client off from a running app.
// A restart can race the old copy on its way out, so it's asked a few times, `pause` apart.
public enum SocketClaim {
    public static func mayTake(tries: Int = 5, answers: () -> Bool, pause: () -> Void) -> Bool {
        for attempt in 1...max(1, tries) {
            guard answers() else { return true }
            if attempt < tries { pause() }
        }
        return false
    }
}
