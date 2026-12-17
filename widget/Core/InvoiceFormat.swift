import Foundation

nonisolated(unsafe) private let decimalPattern = /(-?)(0|[1-9][0-9]{0,21})(?:\.([0-9]{1,8}))?/
nonisolated(unsafe) private let plainDatePattern = /[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])/
nonisolated(unsafe) private let zonelessDateTimePattern =
    /([0-9]{4})-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):([0-5][0-9])(?::[0-5][0-9](?:\.[0-9]+)?)?/
nonisolated(unsafe) private let accountPattern = /[0-9A-Z]{10,34}/

/// Works on the digits, never on a `Double`, so nothing is rounded. Grouping starts at five integer digits, as `formatAmount`'s does.
func formatDecimal(_ text: String, minFractionDigits: Int) -> String? {
    guard let match = text.wholeMatch(of: decimalPattern) else { return nil }
    var fraction = String(match.3 ?? "")
    while fraction.hasSuffix("0") { fraction.removeLast() }
    fraction += String(repeating: "0", count: max(0, minFractionDigits - fraction.count))
    var integer = String(match.2)
    if integer.count >= 5 {
        let digits = Array(integer)
        let head = digits.count % 3
        let groups = (head == 0 ? [] : [String(digits[..<head])])
            + stride(from: head, to: digits.count, by: 3).map { String(digits[$0..<$0 + 3]) }
        integer = groups.joined(separator: "\u{00A0}")
    }
    return match.1 + integer + (fraction.isEmpty ? "" : "," + fraction)
}

/// `YYYY-MM-DD` to `DD.MM.YYYY` by reordering the string: a date is not an instant, so no time zone is involved.
func plainDate(_ text: String) -> String? {
    text.wholeMatch(of: plainDatePattern) == nil ? nil : reverseDate(text, separator: ".")
}

/// An invoice date-time: `xsd:dateTime` allows no zone, and then the digits are shown as written, with no conversion.
func invoiceDateTime(_ text: String) -> String? {
    if let match = text.wholeMatch(of: zonelessDateTimePattern) { return "\(match.3).\(match.2).\(match.1) \(match.4):\(match.5)" }
    return warsawDateTime(text)
}

func groupAccount(_ raw: String) -> String? {
    guard raw.wholeMatch(of: accountPattern) != nil else { return nil }
    let digits = Array(raw)
    let head = digits.count % 4
    let groups = (head == 0 ? [] : [String(digits[..<head])])
        + stride(from: head, to: digits.count, by: 4).map { String(digits[$0..<$0 + 4]) }
    return groups.joined(separator: " ")
}
