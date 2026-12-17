import Foundation

nonisolated(unsafe) private let currencyPattern = /[A-Z]{3}/

let unreadableLedger = "Uszkodzony plik ledger.jsonl"

/// An overflow in a sum over the ledger means a damaged ledger, never a crash: use with the `…ReportingOverflow` operations.
func checked(_ result: (partialValue: Int64, overflow: Bool)) throws -> Int64 {
    if result.overflow { throw KsefError(unreadableLedger) }
    return result.partialValue
}

/// Sums of money in whole grosze, per currency.
struct Totals: Equatable, ExpressibleByDictionaryLiteral {
    private(set) var sums: [String: Int64] = [:]

    init() {}

    init(dictionaryLiteral elements: (String, Int64)...) {
        for (currency, sum) in elements { sums[currency, default: 0] += sum }
    }

    /// False, and nothing added, when the amount is not whole grosze (`grosze(_:)`) or the sum would overflow.
    @discardableResult
    mutating func add(_ amount: Double, _ currency: String) -> Bool {
        guard let value = grosze(amount), (try? addGrosze(value, currency)) != nil else { return false }
        return true
    }

    mutating func addGrosze(_ value: Int64, _ currency: String) throws {
        sums[currency] = try checked(sums[currency, default: 0].addingReportingOverflow(value))
    }

    mutating func add(_ other: Totals) throws {
        for (currency, sum) in other.sums { try addGrosze(sum, currency) }
    }

    var pln: Int64 { sums["PLN", default: 0] }

    /// Every other currency with a non-zero sum, codes ascending.
    var others: [(String, Int64)] { sums.filter { $0.key != "PLN" && $0.value != 0 }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }
}

/// A currency from the ledger is shown as is only when it is three capitals; anything else is cut down like any other text.
func currencyText(_ code: String) -> String {
    if code.wholeMatch(of: currencyPattern) != nil { return code }
    let shown = displayText(code, limit: 3)
    return shown.isEmpty ? "?" : shown
}

func formatGrosze(_ grosze: Int64, _ currency: String) -> String { formatAmount(Double(grosze) / 100, currencyText(currency)) }

/// PLN always, then every other currency with a non-zero sum, codes ascending.
func formatTotals(_ totals: Totals) -> String {
    ([formatGrosze(totals.pln, "PLN")] + totals.others.map { formatGrosze($0.1, $0.0) }).joined(separator: " + ")
}
