import Foundation

// iPhone Mirroring hands typed text to the phone through Remote Text Input (RTI): when a
// field on the phone takes focus, the phone opens a session and the mirror adds a hidden text
// view to its window, which the keys (and cmd+v) go into. With no session the mirror drops
// them without a word, while taps and its menu commands still work. Nothing in Accessibility
// shows the session, but the mirror logs each step, so these read its log lines (`log show
// --style ndjson`, one JSON object a line, oldest first).
public enum MirrorText {
    public enum Link: Equatable { case open, closed, unknown }

    // Whether a session is open, from the mirror's RTI log lines. Unknown when none of them
    // says either way (it's been quiet longer than the lines go back).
    public static func link(ndjson: String) -> Link {
        var state = Link.unknown
        for message in messages(ndjson) {
            // Opening a session logs removeRemoteTextInputViewIfExists() and then
            // addRemoteTextInputView(_:); closing one logs "Removing remoteTextInputView".
            // The old view's "deinit" can come after a new one is added, so it's no sign.
            if message.hasPrefix("addRemoteTextInputView") { state = .open }
            if message.hasPrefix("Removing remoteTextInputView") { state = .closed }
        }
        return state
    }

    // Whether the phone's field changed after a moment: the mirror logs a
    // sessionDocumentDidChange step each time the text in the phone's field changes.
    public static func changed(ndjson: String, after: Date) -> Bool {
        entries(ndjson).contains { $0.message.contains("sessionDocumentDidChange") && ($0.time.map { $0 >= after } ?? false) }
    }

    static func messages(_ ndjson: String) -> [String] { entries(ndjson).map(\.message) }

    static func entries(_ ndjson: String) -> [(message: String, time: Date?)] {
        ndjson.split(separator: "\n").compactMap { line in
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let message = obj["eventMessage"] as? String else { return nil }
            return (message, (obj["timestamp"] as? String).flatMap { clock.date(from: $0) })
        }
    }

    // As `log` writes them: 2026-11-22 07:58:48.549262+0800.
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        return f
    }()
}
