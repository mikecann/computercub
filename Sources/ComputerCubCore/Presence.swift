import Foundation

// Is Mike at the Mac? The idle clock (HIDIdleTime: seconds since the last key or mouse
// input) says, except that it counts ComputerCub's own borrows of the pointer or the front
// app as input too. So each borrow notes when his own last input was as it started, and
// while the clock's last input is a borrow's, that's what counts. Until 1 Dec 2026 every
// borrow read as "he's away", even a --pointer click made while he sat reading, which let
// the next mirror scroll take his pointer.
// Pure, so tests don't need the HID system.
public struct Presence {
    // When the last borrow ended (its own events land up to 2 s after).
    public private(set) var lastBorrow: Date?
    // His last input before it, or nil when that isn't known.
    public private(set) var lastHuman: Date?

    public init() {}

    // When his last input was, given the idle clock now: the clock's, unless its last
    // input was a borrow's own.
    public func lastInput(idle: TimeInterval, now: Date) -> Date? {
        if let lastBorrow, idle + 2 >= now.timeIntervalSince(lastBorrow) { return lastHuman }
        return now.addingTimeInterval(-idle)
    }

    // Whether he's used the Mac in the last `within` seconds.
    public func active(idle: TimeInterval, now: Date, within: TimeInterval = 120) -> Bool {
        guard let last = lastInput(idle: idle, now: now) else { return false }
        return now.timeIntervalSince(last) < within
    }

    // As a borrow ends. humanBefore is lastInput as it started, before it posted anything;
    // backDuring is a sign he came back meanwhile (his keys held, or an app of his own
    // brought forward), so the clock's last input is his.
    public mutating func borrowEnded(at end: Date, humanBefore: Date?, backDuring: Bool = false) {
        lastBorrow = end
        lastHuman = backDuring ? end : humanBefore
    }
}
