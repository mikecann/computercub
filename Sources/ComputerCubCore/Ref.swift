// What refs look like: e12 for an element, w3 for a window. One place for it rather than
// a regular expression at every command that takes either.
public enum Ref {
    public static func isElement(_ s: String) -> Bool { shaped(s, "e") }
    public static func isWindow(_ s: String) -> Bool { shaped(s, "w") }

    private static func shaped(_ s: String, _ letter: Character) -> Bool {
        s.first == letter && s.count > 1 && s.dropFirst().allSatisfy { $0.isASCII && $0.isNumber }
    }
}
