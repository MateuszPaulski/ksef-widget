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
    /// Date, number and type; the amount is its own field so that no number can fake one.
    public let text: String
    public let amount: String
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

/// Pinned in the design (7.14.3).
public let summaryDisclaimer =
    "To szacunek, nie rozliczenie podatkowe. Liczony tylko z faktur w KSeF, według miesiąca wystawienia faktury — VAT i przychód "
    + "mogą należeć do innego miesiąca (np. gdy fakturę wystawiasz po wykonaniu usługi), a VAT naliczony można odliczyć także "
    + "później. Nie uwzględnia sprzedaży zaewidencjonowanej tylko na kasie fiskalnej, zakupów spoza KSeF (np. z zagranicy), "
    + "ograniczeń w odliczaniu VAT (np. 50% przy samochodach), składek ZUS i zdrowotnej ani innych odliczeń. VAT obejmuje "
    + "faktury w walutach obcych (KSeF podaje VAT w złotych); ryczałt liczony jest tylko z faktur w złotych. Ryczałt liczony "
    + "za ten sam okres co VAT i według jednej stawki — przy kilku stawkach to przybliżenie. Sprawdź kwoty w swojej ewidencji "
    + "lub u księgowej."

private let monthNames = [
    "Styczeń", "Luty", "Marzec", "Kwiecień", "Maj", "Czerwiec", "Lipiec", "Sierpień", "Wrzesień", "Październik", "Listopad", "Grudzień",
]
private let advanceInvoiceTypes: Set<String> = ["Zal", "Roz", "KorZal", "KorRoz"]
private let romanQuarters = ["I", "II", "III", "IV"]
private let topPartyCount = 5
private let nameLimit = 120
private let invoiceNumberLimit = 60
private let identifierLimit = 40
private let messageLimit = 300
nonisolated(unsafe) private let invoiceHashPattern = /[A-Za-z0-9+\/]{43}=/  // SHA-256, Base64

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
    var year: Int { Int(entry.issueDate.prefix(4)) ?? 0 }
    var month: Int { Int(entry.issueDate.dropFirst(5).prefix(2)) ?? 0 }
}

private struct MonthSums {
    var expenses = Totals()
    var incomes = Totals()
    var inputVat: Int64 = 0
    var outputVat: Int64 = 0
    var excludedPurchases = 0

    mutating func add(_ priced: PricedEntry, excluded: Set<String>) throws {
        switch priced.entry.subjectType {
        case .buyer:
            try expenses.addGrosze(priced.net, priced.entry.currency)
            inputVat = try checked(inputVat.addingReportingOverflow(priced.vat))
            if excluded.contains(priced.entry.ksefNumber) { excludedPurchases += 1 }
        case .seller:
            try incomes.addGrosze(priced.net, priced.entry.currency)
            outputVat = try checked(outputVat.addingReportingOverflow(priced.vat))
        }
    }

    mutating func add(_ other: MonthSums) throws {
        for (currency, sum) in other.expenses.sums { try expenses.addGrosze(sum, currency) }
        for (currency, sum) in other.incomes.sums { try incomes.addGrosze(sum, currency) }
        inputVat = try checked(inputVat.addingReportingOverflow(other.inputVat))
        outputVat = try checked(outputVat.addingReportingOverflow(other.outputVat))
        excludedPurchases += other.excludedPurchases
    }

    func row(_ label: String) throws -> MonthRow {
        MonthRow(
            label: label, expenses: cells(expenses), incomes: cells(incomes),
            inputVat: formatGrosze(inputVat, "PLN") + (excludedPurchases > 0 ? "*" : ""),
            outputVat: formatGrosze(outputVat, "PLN"),
            difference: formatGrosze(try checked(outputVat.subtractingReportingOverflow(inputVat)), "PLN")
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
    let dateIsValid = entry.issueDate.wholeMatch(of: issueDatePattern) != nil
    var text = "\(dateIsValid ? polishDate(entry.issueDate) : displayText(entry.issueDate, limit: 20)) · \(number)"
    if entry.invoiceType != "Vat" { text += " · " + displayText(entry.invoiceType, limit: 20) }
    let sellerNip = entry.subjectType == .buyer ? entry.counterpartyId : settings.nip
    var url: String?
    if dateIsValid, let hash = entry.invoiceHash, hash.wholeMatch(of: invoiceHashPattern) != nil, let sellerNip, !sellerNip.isEmpty {
        url = invoiceViewUrl(settings.environment, sellerNip: sellerNip, issueDate: entry.issueDate, invoiceHash: hash)
    }
    return InvoiceRow(
        id: entry.ksefNumber, text: text, amount: formatGrosze(priced.net, entry.currency), url: url,
        excludable: entry.subjectType == .buyer && entry.ksefNumber.wholeMatch(of: ksefNumberPattern) != nil,
        excluded: entry.subjectType == .buyer && excluded.contains(entry.ksefNumber)
    )
}

private func topParties(_ entries: [PricedEntry], settings: Settings, excluded: Set<String>, remainderName: String) throws -> [PartyRow] {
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
        try party.totals.addGrosze(priced.net, entry.currency)
        party.count += 1
        party.invoices.append((entry.issueDate + entry.ksefNumber, invoiceRow(priced, settings: settings, excluded: excluded)))
        accumulators[key] = party
    }
    let ranked = accumulators.map { (key: $0.key, name: $0.value.label ?? $0.value.fallback, party: $0.value) }.sorted {
        if $0.party.totals.pln != $1.party.totals.pln { return $0.party.totals.pln > $1.party.totals.pln }
        return $0.name != $1.name ? $0.name < $1.name : $0.key < $1.key
    }
    func newestFirst(_ invoices: [(order: String, row: InvoiceRow)]) -> [InvoiceRow] { invoices.sorted { $0.order > $1.order }.map(\.row) }
    var rows = ranked.prefix(topPartyCount).map { item in
        PartyRow(
            id: item.key, name: item.name, identifier: item.party.label == nil ? nil : item.party.identifier,
            amount: formatTotals(item.party.totals), count: "\(item.party.count) \(invoicesLabel(item.party.count))",
            invoices: newestFirst(item.party.invoices)
        )
    }
    let rest = ranked.dropFirst(topPartyCount)
    if !rest.isEmpty {
        var totals = Totals()
        for item in rest { for (currency, sum) in item.party.totals.sums { try totals.addGrosze(sum, currency) } }
        let count = rest.reduce(0) { $0 + $1.party.count }
        rows.append(PartyRow(
            id: "remainder", name: remainderName, identifier: nil, amount: formatTotals(totals),
            count: "\(count) \(invoicesLabel(count))", invoices: newestFirst(rest.flatMap(\.party.invoices))
        ))
    }
    return rows
}

private func yearContent(
    _ year: Int, entries: [PricedEntry], lastMonthShown: Int, settings: Settings, excluded: Set<String>
) throws -> YearContent {
    let ofYear = entries.filter { $0.entry.issueDate.hasPrefix("\(year)-") }
    var byMonth = [MonthSums](repeating: MonthSums(), count: 12)
    for priced in ofYear where (1...12).contains(priced.month) { try byMonth[priced.month - 1].add(priced, excluded: excluded) }
    var total = MonthSums()
    for sums in byMonth { try total.add(sums) }
    return try YearContent(
        year: year,
        months: (0..<lastMonthShown).map { try byMonth[$0].row(monthNames[$0]) },
        total: total.row("Razem"),
        suppliers: topParties(
            ofYear.filter { $0.entry.subjectType == .buyer }, settings: settings, excluded: excluded, remainderName: "Pozostali dostawcy"
        ),
        clients: topParties(
            ofYear.filter { $0.entry.subjectType == .seller }, settings: settings, excluded: excluded, remainderName: "Pozostali klienci"
        ),
        captionNote: total.excludedPurchases > 0 ? "* zawiera faktury pominięte w szacunku." : nil
    )
}

private struct Period {
    let year: Int
    let months: ClosedRange<Int>
    let title: String
    let id: String
}

/// The period holding `month` and the one before it, which may lie in the previous year.
private func periods(year: Int, month: Int, kind: VatPeriod) -> (current: Period, previous: Period) {
    func monthly(_ year: Int, _ month: Int) -> Period {
        Period(year: year, months: month...month, title: "\(monthNames[month - 1]) \(year)", id: "\(year)-\(String(format: "%02d", month))")
    }
    func quarterly(_ year: Int, _ quarter: Int) -> Period {
        Period(year: year, months: (3 * quarter + 1)...(3 * quarter + 3), title: "\(romanQuarters[quarter]) kwartał \(year)", id: "\(year)-Q\(quarter + 1)")
    }
    switch kind {
    case .monthly:
        return (monthly(year, month), month == 1 ? monthly(year - 1, 12) : monthly(year, month - 1))
    case .quarterly:
        let quarter = (month - 1) / 3
        return (quarterly(year, quarter), quarter == 0 ? quarterly(year - 1, 3) : quarterly(year, quarter - 1))
    }
}

private func foreignInvoicesNote(count: Int, sums: [(String, Int64)]) -> String {
    "Pominięte w ryczałcie: \(count) \(invoicesLabel(count)) w innych walutach (\(sums.map { formatGrosze($0.1, $0.0) }.joined(separator: " + ")))"
}

private func estimateCard(
    _ period: Period, ongoing: Bool, since: Int, entries: [PricedEntry], settings: Settings, excluded: Set<String>
) throws -> EstimateCard {
    let title = period.title + (ongoing ? " (okres trwa)" : "")
    guard period.year >= since else {
        return EstimateCard(
            id: period.id, title: title, lines: ["Brak danych za ten okres: podsumowanie obejmuje faktury od 1 stycznia \(since)."], notes: []
        )
    }
    var outputVat: Int64 = 0
    var inputVat: Int64 = 0
    var sales = Totals()
    var foreignSales = 0
    var advance = 0
    var excludedCount = 0
    var excludedVat: Int64 = 0
    for priced in entries where priced.year == period.year && period.months.contains(priced.month) {
        let entry = priced.entry
        if advanceInvoiceTypes.contains(entry.invoiceType) { advance += 1 }
        switch entry.subjectType {
        case .seller:
            outputVat = try checked(outputVat.addingReportingOverflow(priced.vat))
            try sales.addGrosze(priced.net, entry.currency)
            if entry.currency != "PLN" { foreignSales += 1 }
        case .buyer where excluded.contains(entry.ksefNumber):
            excludedCount += 1
            excludedVat = try checked(excludedVat.addingReportingOverflow(priced.vat))
        case .buyer:
            inputVat = try checked(inputVat.addingReportingOverflow(priced.vat))
        }
    }
    let balance = try checked(outputVat.subtractingReportingOverflow(inputVat))
    let surplus = try checked(Int64.zero.subtractingReportingOverflow(balance))
    let result = balance >= 0 ? "do zapłaty \(formatGrosze(balance, "PLN"))" : "nadwyżka naliczonego \(formatGrosze(surplus, "PLN"))"
    var lines = ["VAT należny \(formatGrosze(outputVat, "PLN")) − VAT naliczony \(formatGrosze(inputVat, "PLN")) = \(result)"]
    var notes: [String] = []
    if let permille = settings.ryczaltRatePermille {
        let revenue = sales.pln
        let tax = revenue > 0
            ? try checked(checked(revenue.multipliedReportingOverflow(by: Int64(permille))).addingReportingOverflow(500)) / 1000 : 0
        let rate = ryczaltRateText(permille)
        lines.append("Ryczałt \(rate)%: przychód netto \(formatGrosze(revenue, "PLN")) × \(rate)% = \(formatGrosze(tax, "PLN"))")
        if foreignSales > 0, !sales.others.isEmpty { notes.append(foreignInvoicesNote(count: foreignSales, sums: sales.others)) }
    } else {
        lines.append("Ryczałt: ustaw stawkę w Ustawieniach, aby zobaczyć szacunek.")
    }
    if advance > 0 {
        notes.append("W tym okresie są faktury zaliczkowe lub rozliczeniowe (\(advance)) — kwoty mogą być policzone podwójnie.")
    }
    if excludedCount > 0 {
        notes.append(
            "Pominięte przez Ciebie: \(excludedCount) \(invoicesLabel(excludedCount)) zakupu — VAT naliczony \(formatGrosze(excludedVat, "PLN")) nie jest wliczony."
        )
    }
    return EstimateCard(id: period.id, title: title, lines: lines, notes: notes)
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
    var excluded = Set<String>()
    if let exclusionsURL {
        let list = readEstimateExclusions(exclusionsURL)
        excluded = list.excluded
        if list.unreadable {
            notices.append(SummaryNotice(text: "Nie można odczytać listy pominiętych faktur — szacunek liczy wszystkie.", tone: .warning))
        }
    }
    do {
        let years = try (since <= currentYear - 1 ? [currentYear, currentYear - 1] : [currentYear]).map { year in
            // A future-dated invoice extends the table, so that the total stays the sum of the rows.
            let lastMonth = year == currentYear
                ? max(currentMonth, priced.filter { $0.entry.issueDate.hasPrefix("\(year)-") }.map(\.month).max() ?? 0) : 12
            return try yearContent(year, entries: priced, lastMonthShown: min(lastMonth, 12), settings: settings, excluded: excluded)
        }
        let (current, previous) = periods(year: currentYear, month: currentMonth, kind: settings.vatPeriod ?? .monthly)
        let estimates = try [(current, true), (previous, false)].map {
            try estimateCard($0.0, ongoing: $0.1, since: since, entries: priced, settings: settings, excluded: excluded)
        }
        return SummaryContent(notices: notices, estimates: estimates, years: years)
    } catch {
        return notice("Podsumowanie niedostępne: \(unreadableLedger)", .error)
    }
}
