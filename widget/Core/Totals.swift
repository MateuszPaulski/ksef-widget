import Foundation

/// Sums of money in whole grosze, per currency.
struct Totals: Equatable, ExpressibleByDictionaryLiteral {
    private(set) var sums: [String: Int64] = [:]

    init() {}

    init(dictionaryLiteral elements: (String, Int64)...) {
        for (currency, sum) in elements { sums[currency, default: 0] += sum }
    }

    /// False, and nothing added, when the amount is not whole grosze (`grosze(_:)`).
    @discardableResult
    mutating func add(_ amount: Double, _ currency: String) -> Bool {
        guard let value = grosze(amount) else { return false }
        sums[currency, default: 0] += value
        return true
    }

    mutating func addGrosze(_ value: Int64, _ currency: String) { sums[currency, default: 0] += value }

    var pln: Int64 { sums["PLN", default: 0] }

    /// Every other currency with a non-zero sum, codes ascending.
    var others: [(String, Int64)] { sums.filter { $0.key != "PLN" && $0.value != 0 }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }

    var isZero: Bool { sums.values.allSatisfy { $0 == 0 } }
}

func formatGrosze(_ grosze: Int64, _ currency: String) -> String { formatAmount(Double(grosze) / 100, currency) }

/// PLN always, then every other currency with a non-zero sum, codes ascending.
func formatTotals(_ totals: Totals) -> String {
    ([formatGrosze(totals.pln, "PLN")] + totals.others.map { formatGrosze($0.1, $0.0) }).joined(separator: " + ")
}
