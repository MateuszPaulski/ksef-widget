import Foundation

public enum SummaryTone: Sendable { case secondary, warning, error }

public struct SummaryNotice: Equatable, Sendable {
    public let text: String
    public let tone: SummaryTone
}

public struct MonthRow: Equatable, Sendable, Identifiable {
    public var id: String { label }
    public let label: String
    public let expenses: [String]
    public let incomes: [String]
    public let inputVat: String
    public let outputVat: String
    public let difference: String
}

public struct InvoiceRow: Equatable, Sendable, Identifiable {
    public let id: String  // KSeF number
    public let text: String
    public let url: String?
    public let excludable: Bool
    public let excluded: Bool
}

public struct PartyRow: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let identifier: String?
    public let amount: String
    public let count: String
    public let invoices: [InvoiceRow]
}

public struct YearContent: Equatable, Sendable, Identifiable {
    public var id: Int { year }
    public let year: Int
    public let months: [MonthRow]
    public let total: MonthRow
    public let suppliers: [PartyRow]
    public let clients: [PartyRow]
    public let captionNote: String?
}

public struct EstimateCard: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let lines: [String]
    public let notes: [String]
}

public struct SummaryContent: Equatable, Sendable {
    public let notices: [SummaryNotice]
    public let estimates: [EstimateCard]
    public let years: [YearContent]
}

private let monthNames = [
    "Styczeń", "Luty", "Marzec", "Kwiecień", "Maj", "Czerwiec", "Lipiec", "Sierpień", "Wrzesień", "Październik", "Listopad", "Grudzień",
]
private let topPartyCount = 5
private let nameLimit = 120
private let invoiceNumberLimit = 60
private let identifierLimit = 40
private let messageLimit = 300
private let unreadableLedger = "Uszkodzony plik ledger.jsonl"

/// The noun after the count: 1 faktura, 2–4 faktury (not 12–14), else faktur.
func invoicesLabel(_ n: Int) -> String {
    let lastTwo = n % 100
    if n == 1 { return "faktura" }
    return n % 10 >= 2 && n % 10 <= 4 && (lastTwo < 12 || lastTwo > 14) ? "faktury" : "faktur"
}

private struct PricedEntry {
    let entry: LedgerEntry
    let net: Int64
    let vat: Int64
    var month: Int { Int(entry.issueDate.dropFirst(5).prefix(2)) ?? 0 }
}

private struct MonthSums {
    var expenses = Totals()
    var incomes = Totals()
    var inputVat: Int64 = 0
    var outputVat: Int64 = 0

    mutating func add(_ priced: PricedEntry) {
        switch priced.entry.subjectType {
        case .buyer:
            expenses.addGrosze(priced.net, priced.entry.currency)
            inputVat += priced.vat
        case .seller:
            incomes.addGrosze(priced.net, priced.entry.currency)
            outputVat += priced.vat
        }
    }

    mutating func add(_ other: MonthSums) {
        for (currency, sum) in other.expenses.sums { expenses.addGrosze(sum, currency) }
        for (currency, sum) in other.incomes.sums { incomes.addGrosze(sum, currency) }
        inputVat += other.inputVat
        outputVat += other.outputVat
    }

    func row(_ label: String) -> MonthRow {
        MonthRow(
            label: label, expenses: cells(expenses), incomes: cells(incomes), inputVat: formatGrosze(inputVat, "PLN"),
            outputVat: formatGrosze(outputVat, "PLN"), difference: formatGrosze(outputVat - inputVat, "PLN")
        )
    }

    private func cells(_ totals: Totals) -> [String] {
        [formatGrosze(totals.pln, "PLN")] + totals.others.map { "+ " + formatGrosze($0.1, $0.0) }
    }
}

private enum PartyKind {
    case identified(type: String, id: String), unidentified, unknown
}

private func partyKind(_ entry: LedgerEntry) -> PartyKind {
    guard let type = entry.counterpartyType else { return .unknown }
    guard type != "None", let id = entry.counterpartyId, !id.isEmpty else { return .unidentified }
    return .identified(type: type, id: id)
}

private func identifierText(type: String, id: String) -> String {
    let shown = displayText(id, limit: identifierLimit)
    let prefix = switch type {
    case "Nip": "NIP"
    case "VatUe": "VAT UE"
    default: "Identyfikator"
    }
    return shown.isEmpty ? prefix : "\(prefix) \(shown)"
}

private struct PartyAccumulator {
    var label: String?
    let identifier: String?
    let fallback: String
    var totals = Totals()
    var count = 0
    var invoices: [(order: String, row: InvoiceRow)] = []
}

private func polishDate(_ issueDate: String) -> String {
    issueDate.split(separator: "-", omittingEmptySubsequences: false).reversed().joined(separator: ".")
}

private func invoiceRow(_ priced: PricedEntry, settings: Settings, excluded: Set<String>) -> InvoiceRow {
    let entry = priced.entry
    var number = displayText(entry.invoiceNumber ?? "", limit: invoiceNumberLimit)
    if number.isEmpty { number = displayText(entry.ksefNumber, limit: invoiceNumberLimit) }
    var text = "\(polishDate(entry.issueDate)) · \(number) · \(formatGrosze(priced.net, entry.currency))"
    if entry.invoiceType != "Vat" { text += " · " + displayText(entry.invoiceType, limit: 20) }
    let sellerNip = entry.subjectType == .buyer ? entry.counterpartyId : settings.nip
    var url: String?
    if let hash = entry.invoiceHash, let sellerNip, !sellerNip.isEmpty {
        url = invoiceViewUrl(settings.environment, sellerNip: sellerNip, issueDate: entry.issueDate, invoiceHash: hash)
    }
    return InvoiceRow(
        id: entry.ksefNumber, text: text, url: url,
        excludable: entry.subjectType == .buyer && entry.ksefNumber.wholeMatch(of: ksefNumberPattern) != nil,
        excluded: excluded.contains(entry.ksefNumber)
    )
}

private func topParties(_ entries: [PricedEntry], settings: Settings, excluded: Set<String>) -> [PartyRow] {
    var accumulators: [String: PartyAccumulator] = [:]
    for priced in entries {
        let entry = priced.entry
        let (key, identifier, fallback): (String, String?, String) = switch partyKind(entry) {
        case .identified(let type, let id):
            ("\(type) \(id)", identifierText(type: type, id: id), identifierText(type: type, id: id))
        case .unidentified: ("none", nil, "Nabywcy bez identyfikatora")
        case .unknown: ("unknown", nil, "Kontrahent nieznany")
        }
        var party = accumulators[key] ?? PartyAccumulator(label: nil, identifier: identifier, fallback: fallback)
        if identifier != nil {
            let name = displayText(entry.counterpartyName ?? "", limit: nameLimit)
            if !name.isEmpty { party.label = name }
        }
        party.totals.addGrosze(priced.net, entry.currency)
        party.count += 1
        party.invoices.append((entry.issueDate + entry.ksefNumber, invoiceRow(priced, settings: settings, excluded: excluded)))
        accumulators[key] = party
    }
    let rows = accumulators.filter { !$0.value.totals.isZero }.map { key, party in
        (pln: party.totals.pln, row: PartyRow(
            id: key, name: party.label ?? party.fallback, identifier: party.identifier, amount: formatTotals(party.totals),
            count: "\(party.count) \(invoicesLabel(party.count))",
            invoices: party.invoices.sorted { $0.order > $1.order }.map(\.row)
        ))
    }
    let ranked = rows.sorted { $0.pln != $1.pln ? $0.pln > $1.pln : $0.row.name < $1.row.name }
    return ranked.prefix(topPartyCount).map(\.row)
}

private func yearContent(
    _ year: Int, entries: [PricedEntry], lastMonthShown: Int, settings: Settings, excluded: Set<String>
) -> YearContent {
    let ofYear = entries.filter { $0.entry.issueDate.hasPrefix("\(year)-") }
    var byMonth = [MonthSums](repeating: MonthSums(), count: 12)
    for priced in ofYear where (1...12).contains(priced.month) { byMonth[priced.month - 1].add(priced) }
    var total = MonthSums()
    for sums in byMonth { total.add(sums) }
    return YearContent(
        year: year,
        months: (0..<lastMonthShown).map { byMonth[$0].row(monthNames[$0]) },
        total: total.row("Razem"),
        suppliers: topParties(ofYear.filter { $0.entry.subjectType == .buyer }, settings: settings, excluded: excluded),
        clients: topParties(ofYear.filter { $0.entry.subjectType == .seller }, settings: settings, excluded: excluded),
        captionNote: nil
    )
}

/// Read-only: opens the ledger without truncating it and never writes to the invoice folder.
public func loadSummary(settings: Settings, now: Date, exclusionsURL: URL?, salesProblem: String?) -> SummaryContent {
    func notice(_ text: String, _ tone: SummaryTone) -> SummaryContent {
        SummaryContent(notices: [SummaryNotice(text: text, tone: tone)], estimates: [], years: [])
    }
    let dataDir = URL(fileURLWithPath: settings.dataDir)
    let ledger: Ledger
    do {
        _ = try checkDataFolder(dataDir, settings: settings)
        ledger = try Ledger.open(dataDir: dataDir, truncate: false)
    } catch {
        return notice("Podsumowanie niedostępne: \(displayText(errorMessage(error), limit: messageLimit))", .error)
    }
    guard let completedAt = ledger.completeAt.flatMap(KsefTime.millis) else {
        return notice("Podsumowanie w przygotowaniu — pierwsze pobranie z KSeF jeszcze się nie zakończyło.", .warning)
    }
    var priced: [PricedEntry] = []
    for entry in ledger.entries {
        guard let net = grosze(entry.netAmount), let vat = grosze(entry.vatAmount) else {
            return notice("Podsumowanie niedostępne: \(unreadableLedger)", .error)
        }
        priced.append(PricedEntry(entry: entry, net: net, vat: vat))
    }

    var notices = [SummaryNotice(text: "Stan na \(warsawStamp(KsefTime.date(millis: completedAt)))", tone: .secondary)]
    if !ledger.skipped.isEmpty {
        notices.append(SummaryNotice(
            text: "Pominięte faktury z nieprawidłowymi metadanymi: \(ledger.skipped.count) (nie są wliczone).", tone: .warning
        ))
    }
    if ledger.duplicates > 0 {
        notices.append(SummaryNotice(text: "Pominięte powtórzone wpisy w pliku ledger.jsonl: \(ledger.duplicates).", tone: .warning))
    }
    if let salesProblem {
        let reason = displayText(salesProblem, limit: 200)
        notices.append(SummaryNotice(text: reason.isEmpty ? "Nie pobrano faktur sprzedaży." : "Nie pobrano faktur sprzedaży: \(reason)", tone: .warning))
    }

    let today = warsawDay(now)
    let currentYear = Int(today.prefix(4))!
    let currentMonth = Int(today.dropFirst(5).prefix(2))!
    let since = ledger.since ?? currentYear
    let excluded = Set<String>()
    let years = (since <= currentYear - 1 ? [currentYear, currentYear - 1] : [currentYear]).map { year in
        // A future-dated invoice extends the table, so that the total stays the sum of the rows.
        let lastMonth = year == currentYear
            ? max(currentMonth, priced.filter { $0.entry.issueDate.hasPrefix("\(year)-") }.map(\.month).max() ?? 0) : 12
        return yearContent(year, entries: priced, lastMonthShown: min(lastMonth, 12), settings: settings, excluded: excluded)
    }
    return SummaryContent(notices: notices, estimates: [], years: years)
}
