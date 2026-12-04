// Numbers agents type (positions in a shot, seconds to wait) and the way replies echo
// them. Only finite ones: Double("inf") and Double("1e20") parse, and until 4 Dec 2026
// echoing either back (`click w3 inf 5`) converted it to Int and took the service down,
// with every agent's refs.
public enum Numbers {
    // All of `words` as numbers, or nil if any isn't a finite one or there are too many or few.
    public static func parse(_ words: [String], counts: Set<Int>) -> [Double]? {
        guard counts.contains(words.count) else { return nil }
        let v = words.compactMap(Double.init).filter(\.isFinite)
        return v.count == words.count ? v : nil
    }

    // 120 rather than 120.0; anything too big for an Int as it is.
    public static func format(_ v: Double) -> String {
        v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(v)
    }

    // Seconds to wait: a finite number, not below zero.
    public static func seconds(_ s: String) -> Double? {
        Double(s).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }
}
