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
        // Capped so a damaged refs file can't make counting up overflow and trap. Only a
        // damaged file says more: 4.6e18 refs would take far longer than any Mac lasts.
        let start = min(max(1, saved ?? 1), Int.max / 2)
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
