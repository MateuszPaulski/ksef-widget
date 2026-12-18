import AppKit
import KsefCore

/// The app's only pasteboard writer: one plain-text item, never RTF, HTML or a URL type.
@MainActor
struct PlainTextPasteboard {
    static var general: PlainTextPasteboard { PlainTextPasteboard(pasteboard: .general) }

    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard) { self.pasteboard = pasteboard }

    func write(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Writes only a number that `copyableKsefNumber` accepts; false (pasteboard untouched) otherwise.
    @discardableResult
    func writeKsefNumber(_ raw: String) -> Bool {
        guard let number = copyableKsefNumber(raw) else { return false }
        write(number)
        return true
    }
}
