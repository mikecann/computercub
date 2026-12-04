// Which running app a name means. Apps in the Dock come first, so "Chrome" still means
// Google Chrome. Menu bar apps (LSUIElement, no Dock icon, such as Mikey Mouse) are only
// looked at when nothing in the Dock matches, and also answer to their program's name
// ("mikey-mouse", what ps and Activity Monitor show).
// Pure, so tests don't need running apps.
public struct AppCandidate: Equatable {
    public let name: String
    public let bundleID: String?
    public let executable: String?
    public let inDock: Bool

    public init(name: String, bundleID: String?, executable: String?, inDock: Bool) {
        self.name = name
        self.bundleID = bundleID
        self.executable = executable
        self.inDock = inDock
    }
}

public enum AppMatch: Equatable {
    case one(Int)
    case several([Int])
    case none

    public static func pick(_ query: String, in apps: [AppCandidate]) -> AppMatch {
        let q = query.lowercased()
        // An empty name (an unset shell variable) means no app, not every app.
        guard !q.isEmpty else { return .none }
        let name = { (i: Int) in apps[i].name.lowercased() }
        func exact(_ i: Int) -> Bool {
            let a = apps[i]
            return name(i) == q || a.bundleID?.lowercased() == q || (!a.inDock && a.executable?.lowercased() == q)
        }
        func partial(_ i: Int) -> Bool {
            let a = apps[i]
            return name(i).contains(q) || (a.bundleID?.lowercased().contains(q) ?? false)
                || (!a.inDock && (a.executable?.lowercased().contains(q) ?? false))
        }
        let dock = apps.indices.filter { apps[$0].inDock }, bar = apps.indices.filter { !apps[$0].inDock }
        for tier in [dock, bar] { if let i = tier.first(where: exact) { return .one(i) } }
        for tier in [dock, bar] {
            let hits = tier.filter(partial)
            if hits.count == 1 { return .one(hits[0]) }
            // "Chrome" means Google Chrome, not Google Chrome for Testing: the shortest name
            // wins when it starts every other one. A nameless app starts every name, so
            // it never wins this way.
            if let shortest = hits.min(by: { name($0).count < name($1).count }), !name(shortest).isEmpty,
               hits.allSatisfy({ name($0).hasPrefix(name(shortest)) }) {
                return .one(shortest)
            }
            if !hits.isEmpty { return .several(hits) }
        }
        return .none
    }
}
