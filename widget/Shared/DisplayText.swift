import Foundation

private let invisibleControls: Set<UInt32> = Set([0x061C, 0x200E, 0x200F] + Array(0x202A...0x202E) + Array(0x2066...0x2069))

/// U+2800 (braille blank) is a letter-like symbol that draws nothing but is not default-ignorable, unlike the Hangul fillers.
private func isVisible(_ scalar: Unicode.Scalar) -> Bool {
    if scalar.properties.isWhitespace || scalar.properties.isDefaultIgnorableCodePoint || scalar.value == 0x2800 { return false }
    switch scalar.properties.generalCategory {
    case .format, .nonspacingMark, .enclosingMark, .control: return false
    default: return true
    }
}

/// Cc, Zl and Zp (controls, U+2028, U+2029) become a space; bidi marks, embeddings and isolates are removed; the result is
/// trimmed and cut to `limit` Characters and `limit * 4` scalars (plus the ellipsis). Text with nothing visible left is "".
func displayText(_ raw: String, limit: Int) -> String {
    var scalars = String.UnicodeScalarView()
    for scalar in raw.unicodeScalars where !invisibleControls.contains(scalar.value) {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: scalars.append(" ")
        default: scalars.append(scalar)
        }
    }
    let trimmed = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.unicodeScalars.contains(where: isVisible) else { return "" }
    let boundedScalars = trimmed.unicodeScalars.prefix(limit * 4)
    let bounded = String(String.UnicodeScalarView(boundedScalars))
    let scalarCut = boundedScalars.count < trimmed.unicodeScalars.count
    return bounded.count > limit || scalarCut ? String(bounded.prefix(limit - 1)) + "…" : bounded
}

/// `displayText` and whether it cut the text: a cut result differs from the one made with a limit one larger.
func displayTextCut(_ raw: String, limit: Int) -> (text: String, cut: Bool) {
    let text = displayText(raw, limit: limit)
    return (text, text != displayText(raw, limit: limit + 1))
}

/// First Strong Isolate: keeps the direction of attacker-controlled text from leaking into the text around it.
func isolated(_ text: String) -> String { "\u{2068}" + text + "\u{2069}" }

/// Lines split on LF, CR and CRLF; each goes through `displayText`, empty ones are dropped, `maxParagraphs` are kept.
func displayParagraphs(_ raw: String, limit: Int, maxParagraphs: Int) -> (paragraphs: [String], cut: Bool) {
    var paragraphs: [String] = []
    var cut = false
    for line in raw.components(separatedBy: CharacterSet(charactersIn: "\r\n")) {
        let shown = displayTextCut(line, limit: limit)
        guard !shown.text.isEmpty else { continue }
        if paragraphs.count == maxParagraphs { return (paragraphs, true) }
        paragraphs.append(shown.text)
        cut = cut || shown.cut
    }
    return (paragraphs, cut)
}

/// The seller as shown: the sanitised name, or the NIP when nothing visible is left of it.
func sellerDisplayName(_ raw: String, nip: String?, limit: Int) -> String {
    let name = displayText(raw, limit: limit)
    guard name.isEmpty else { return name }
    let nip = nip.map { displayText($0, limit: 20) } ?? ""
    return nip.isEmpty ? "Sprzedawca bez nazwy" : "NIP \(nip)"
}

/// The same line in the menu and the summary window.
func salesProblemText(_ problem: String) -> String {
    let reason = displayText(problem, limit: 200)
    return reason.isEmpty ? "Nie pobrano faktur sprzedaży." : "Nie pobrano faktur sprzedaży: \(reason)"
}

/// The same line in the menu and the summary window.
func ledgerProblemText(_ problem: String) -> String {
    let reason = displayText(problem, limit: 200)
    return reason.isEmpty ? "Podsumowanie nie zostało zaktualizowane." : "Podsumowanie nie zostało zaktualizowane: \(reason)"
}
