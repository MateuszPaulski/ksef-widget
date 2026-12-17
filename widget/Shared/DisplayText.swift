import Foundation

private let invisibleControls: Set<UInt32> = Set([0x061C, 0x200E, 0x200F] + Array(0x202A...0x202E) + Array(0x2066...0x2069))

/// Cc, Zl and Zp (controls, U+2028, U+2029) become a space; bidi marks, embeddings and isolates are removed; the result is trimmed and cut to `limit`.
func displayText(_ raw: String, limit: Int) -> String {
    var scalars = String.UnicodeScalarView()
    for scalar in raw.unicodeScalars where !invisibleControls.contains(scalar.value) {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: scalars.append(" ")
        default: scalars.append(scalar)
        }
    }
    let trimmed = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.count > limit ? String(trimmed.prefix(limit - 1)) + "…" : trimmed
}
