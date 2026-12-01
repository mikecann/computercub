import Foundation

// Is Mike at the Mac? The idle clock (HIDIdleTime: seconds since the last key or mouse
// input) says, except that it counts ComputerCub's own borrows of the pointer or the front
// app as input too. A borrow made while he was away mustn't read as him coming back, so
// it's remembered. One made while he was here proves nothing (--pointer and --front on an
// ordinary window aren't gated), so it isn't: until 1 Dec 2026 every borrow counted, and a
// --pointer click while he sat reading let the next mirror scroll take his pointer.
// Pure, so tests don't need the HID system.
public struct Presence {
    // When the last borrow that counts ended.
    public private(set) var lastBorrow: Date?

    public init() {}

    // Whether he's used the Mac in the last `within` seconds, leaving out a borrow's own
    // input (up to 2 s after it ended, for its last events to land).
    public func active(idle: TimeInterval, now: Date, within: TimeInterval = 120) -> Bool {
        Self.active(idle: idle, sinceBorrow: lastBorrow.map { now.timeIntervalSince($0) }, within: within)
    }

    public static func active(idle: TimeInterval, sinceBorrow: TimeInterval?, within: TimeInterval) -> Bool {
        if let sinceBorrow, idle + 2 >= sinceBorrow { return false }
        return idle < within
    }

    // As a borrow ends. awayAtStart is !active, measured before it posted anything;
    // typedDuring is his keys having been held meanwhile, which says he's back whatever
    // the clock said as it started.
    public mutating func borrowEnded(at end: Date, awayAtStart: Bool, typedDuring: Bool = false) {
        lastBorrow = awayAtStart && !typedDuring ? end : nil
    }
}
