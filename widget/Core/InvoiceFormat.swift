import Foundation

nonisolated(unsafe) private let decimalPattern = /(-?)(0|[1-9][0-9]{0,21})(?:\.([0-9]{1,8}))?/
nonisolated(unsafe) private let plainDatePattern = /([0-9]{4})-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])/
nonisolated(unsafe) private let zonelessDateTimePattern =
    /([0-9]{4})-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):([0-5][0-9])(?::[0-5][0-9](?:\.[0-9]+)?)?/
nonisolated(unsafe) private let accountPattern = /[0-9A-Z]{10,34}/

/// Works on the digits, never on a `Double`, so nothing is rounded. Grouping starts at five integer digits, as `formatAmount`'s does.
func formatDecimal(_ text: String, minFractionDigits: Int) -> String? {
    guard let match = text.wholeMatch(of: decimalPattern) else { return nil }
    var fraction = String(match.3 ?? "")
    while fraction.hasSuffix("0") { fraction.removeLast() }
    fraction += String(repeating: "0", count: max(0, minFractionDigits - fraction.count))
    let integer = match.2.count >= 5 ? grouped(String(match.2), size: 3, separator: "\u{00A0}") : String(match.2)
    return match.1 + integer + (fraction.isEmpty ? "" : "," + fraction)
}

/// `YYYY-MM-DD` to `DD.MM.YYYY` by reordering the string: a date is not an instant, so no time zone is involved.
func plainDate(_ text: String) -> String? {
    guard let match = text.wholeMatch(of: plainDatePattern), isCalendarDate(match.1, match.2, match.3) else { return nil }
    return reverseDate(text, separator: ".")
}

/// The patterns allow day 31 in every month; this is the Gregorian calendar check, leap years included.
private func isCalendarDate(_ year: Substring, _ month: Substring, _ day: Substring) -> Bool {
    guard let year = Int(year), let month = Int(month), let day = Int(day) else { return false }
    let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
    let daysInMonth = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    return (1...12).contains(month) && (1...daysInMonth[month - 1]).contains(day)
}

/// An invoice date-time: `xsd:dateTime` allows no zone, and then the digits are shown as written, with no conversion.
func invoiceDateTime(_ text: String) -> String? {
    if let match = text.wholeMatch(of: zonelessDateTimePattern) {
        guard isCalendarDate(match.1, match.2, match.3) else { return nil }
        return "\(match.3).\(match.2).\(match.1) \(match.4):\(match.5)"
    }
    return warsawDateTime(text)
}

func groupAccount(_ raw: String) -> String? {
    guard raw.wholeMatch(of: accountPattern) != nil else { return nil }
    return grouped(raw, size: 4, separator: " ")
}

/// Groups from the right, so only the first group can be short.
private func grouped(_ text: String, size: Int, separator: String) -> String {
    let characters = Array(text)
    let head = characters.count % size
    let groups = (head == 0 ? [] : [String(characters[..<head])])
        + stride(from: head, to: characters.count, by: size).map { String(characters[$0..<$0 + size]) }
    return groups.joined(separator: separator)
}
