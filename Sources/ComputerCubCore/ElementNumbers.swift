// Element ref numbers (e12). Refs can't survive a restart, but their numbers mustn't be
// reused either, or an agent's old e57 would click whatever got e57 next. Numbers are
// reserved in blocks, saved with the window refs so the file isn't written for every
// element, and a new run starts past the last block. Until 1 Dec 2026 the reservation
// started at 0 rather than at the numbers loaded, so a run that saved a new window ref
// before handing out any element wrote 0, and the run after it started again at e1.
public struct ElementNumbers {
    // Below this, a ref is from before the last restart.
    public let first: Int
    // Past every number handed out or promised; what gets saved.
    public private(set) var reserved: Int
    private var next: Int

    public init(saved: Int? = nil) {
        // Only a damaged refs file says more than Int.max / 2 (4.6e18 refs would outlast any
        // Mac), and counting on from there could overflow and trap, or stop and hand two
        // controls one number. So it starts afresh: past nothing the run before handed out.
        let start = saved.map { $0 > Int.max / 2 ? 1 : max(1, $0) } ?? 1
        next = start
        first = start
        reserved = start
    }

    // The next number, and whether the reservation grew, so it needs saving.
    public mutating func mint() -> (number: Int, save: Bool) {
        let n = next
        next += 1
        guard next > reserved else { return (n, false) }
        reserved = next + 500
        return (n, true)
    }
}
