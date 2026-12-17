import XCTest
@testable import KsefCore

private let NOW = instant("2026-12-15T10:00:00Z")
private let nbsp = "\u{a0}"

private struct Party {
    var type: String?
    var id: String?
    var name: String?
}

final class SummaryTests: XCTestCase {
    private var counter = 0

    private func line(
        _ subject: Subject, _ date: String, _ party: Party? = nil, net: Double, vat: Double = 0, currency: String = "PLN",
        type: String = "Vat", number: String? = nil, hash: String? = "hash"
    ) -> LedgerEntry {
        counter += 1
        let digits = date.replacingOccurrences(of: "-", with: "")
        return LedgerEntry(
            ksefNumber: "2222222222-\(digits)-\(String(format: "%06X", counter))123456-AB", subjectType: subject, issueDate: date,
            invoiceType: type, currency: currency, netAmount: net, grossAmount: net + vat, vatAmount: vat,
            permanentStorageDate: "\(date)T09:00:00.0000000+00:00", invoiceNumber: number ?? "FV/\(counter)", invoiceHash: hash,
            counterpartyType: party?.type, counterpartyId: party?.id, counterpartyName: party?.name
        )
    }

    private func nip(_ id: String, _ name: String? = nil) -> Party { Party(type: "Nip", id: id, name: name) }

    private func settings(_ dir: URL) -> Settings {
        Settings(
            nip: "5265877635", environment: .prod, startDate: "2026-01-01", dataDir: dir.path, verified: true,
            vatPeriod: .monthly, ryczaltRatePermille: 120
        )
    }

    private func folder(
        _ entries: [LedgerEntry], completeAt: String? = "2026-12-15T09:00:00Z", since: Int? = 2026, skipped: [(Subject, String)] = []
    ) throws -> URL {
        let dir = try temporaryDirectory()
        let ledger = try Ledger.open(dataDir: dir)
        for entry in entries { try ledger.add(entry) }
        for (subject, number) in skipped { try ledger.skip(subject, number) }
        if let since { try ledger.setSince(since) }
        if let completeAt { try ledger.writeCompleteAt(instant(completeAt)) }
        return dir
    }

    private func load(_ dir: URL, now: Date = NOW, salesProblem: String? = nil) -> SummaryContent {
        loadSummary(settings: settings(dir), now: now, exclusionsURL: nil, salesProblem: salesProblem)
    }

    private func snapshot(_ dir: URL) throws -> [String: Data] {
        var files: [String: Data] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) {
            files[name] = try Data(contentsOf: dir.appendingPathComponent(name))
        }
        return files
    }

    func testMonthTable() throws {
        let dir = try folder([
            line(.buyer, "2026-01-10", net: 100, vat: 23),
            line(.buyer, "2026-01-20", net: -10, vat: -2.3, type: "Kor"),
            line(.seller, "2026-03-05", net: 1000, vat: 230),
            line(.seller, "2026-03-06", net: 100, vat: 98.42, currency: "EUR"),
            line(.buyer, "2026-12-01", net: 50, currency: "USD"),
            line(.buyer, "2025-12-31", net: 999, vat: 229.77),
        ])

        let year = try XCTUnwrap(load(dir).years.first)

        XCTAssertEqual(year.year, 2026)
        XCTAssertEqual(year.months.count, 12)
        XCTAssertEqual(year.months.map(\.label).first, "Styczeń")
        let january = year.months[0]
        XCTAssertEqual(january.expenses, ["90,00 PLN"])
        XCTAssertEqual(january.incomes, ["0,00 PLN"])
        XCTAssertEqual(january.inputVat, "20,70 PLN")
        XCTAssertEqual(january.outputVat, "0,00 PLN")
        XCTAssertEqual(january.difference, formatAmount(-20.7, "PLN"))
        let march = year.months[2]
        XCTAssertEqual(march.label, "Marzec")
        XCTAssertEqual(march.incomes, ["1000,00 PLN", "+ 100,00 EUR"])
        XCTAssertEqual(march.outputVat, "328,42 PLN")
        XCTAssertEqual(year.months[11].label, "Grudzień")
        XCTAssertEqual(year.months[11].expenses, ["0,00 PLN", "+ 50,00 USD"])
        XCTAssertEqual(year.total.label, "Razem")
        XCTAssertEqual(year.total.difference, "307,72 PLN")
    }

    func testMonthsStopAtTheCurrentMonth() throws {
        let dir = try folder([line(.buyer, "2026-02-10", net: 100)])

        let year = try XCTUnwrap(load(dir, now: instant("2026-03-10T10:00:00Z")).years.first)

        XCTAssertEqual(year.months.map(\.label), ["Styczeń", "Luty", "Marzec"])
    }

    func testAFutureDatedInvoiceExtendsTheTableSoTheTotalStaysTheSumOfTheRows() throws {
        let dir = try folder([line(.buyer, "2026-02-10", net: 100), line(.buyer, "2026-05-10", net: 7)])

        let year = try XCTUnwrap(load(dir, now: instant("2026-03-10T10:00:00Z")).years.first)

        XCTAssertEqual(year.months.count, 5)
        XCTAssertEqual(year.total.expenses, ["107,00 PLN"])
    }

    private func supplierEntries() -> [LedgerEntry] {
        [
            line(.buyer, "2026-02-01", nip("2222222222", "Beta stara"), net: 200, number: "FV/1"),
            line(.buyer, "2026-03-01", nip("2222222222", "Beta Sp. z o.o."), net: 300, number: "FV/2", hash: "hash/+="),
            line(.buyer, "2026-03-02", nip("1111111111", "Alfa"), net: 300),
            line(.buyer, "2026-03-03", net: 50),
            line(.buyer, "2026-03-04", nip("3333333333"), net: 40),
            line(.buyer, "2026-03-05", nip("4444444444", "Delta"), net: 1000, currency: "EUR"),
            line(.buyer, "2026-03-06", nip("5555555555", "Zero"), net: 10),
            line(.buyer, "2026-03-07", nip("5555555555", "Zero"), net: -10, type: "Kor"),
        ]
    }

    func testTopListsGroupByIdentifier() throws {
        let dir = try folder(
            supplierEntries() + [
                line(.seller, "2026-04-01", Party(type: "VatUe", id: "DE123", name: "Kunde GmbH"), net: 30),
                line(.seller, "2026-04-02", Party(type: "Other", id: "X1", name: "Inny"), net: 20),
                line(.seller, "2026-04-03", Party(type: "None", id: nil, name: "Jan"), net: 10),
                line(.seller, "2026-04-04", Party(type: "None", id: nil, name: "Anna"), net: 5),
            ]
        )

        let year = try XCTUnwrap(load(dir).years.first)

        XCTAssertEqual(year.suppliers.map(\.name), ["Beta Sp. z o.o.", "Alfa", "Kontrahent nieznany", "NIP 3333333333", "Delta"])
        XCTAssertEqual(year.suppliers.map(\.identifier), ["NIP 2222222222", "NIP 1111111111", nil, "NIP 3333333333", "NIP 4444444444"])
        XCTAssertEqual(year.suppliers.map(\.amount), ["500,00 PLN", "300,00 PLN", "50,00 PLN", "40,00 PLN", "0,00 PLN + 1000,00 EUR"])
        XCTAssertEqual(year.suppliers.map(\.count), ["2 faktury", "1 faktura", "1 faktura", "1 faktura", "1 faktura"])
        XCTAssertEqual(year.clients.map(\.name), ["Kunde GmbH", "Inny", "Nabywcy bez identyfikatora"])
        XCTAssertEqual(year.clients.map(\.identifier), ["VAT UE DE123", "Identyfikator X1", nil])
        XCTAssertEqual(year.clients.map(\.count), ["1 faktura", "1 faktura", "2 faktury"])
    }

    func testTopListsStopAtFive() throws {
        let entries = (1...7).map { line(.buyer, "2026-03-0\($0)", nip("100000000\($0)", "Dostawca \($0)"), net: Double(10 * $0)) }

        let year = try XCTUnwrap(load(try folder(entries)).years.first)

        XCTAssertEqual(year.suppliers.map(\.name), ["Dostawca 7", "Dostawca 6", "Dostawca 5", "Dostawca 4", "Dostawca 3"])
    }

    func testPartyRowsListTheirInvoicesWithLinks() throws {
        let entries = supplierEntries() + [
            line(.seller, "2026-04-01", Party(type: "Nip", id: "6666666666", name: "Klient"), net: 20, number: "FS/1", hash: "klient"),
            line(.seller, "2026-04-02", Party(type: "Nip", id: "6666666666", name: "Klient"), net: 5, type: "Kor", number: "FS/2", hash: nil),
        ]

        let year = try XCTUnwrap(load(try folder(entries)).years.first)

        let beta = try XCTUnwrap(year.suppliers.first)
        XCTAssertEqual(beta.invoices.map(\.text), ["01.03.2026 · FV/2 · 300,00 PLN", "01.02.2026 · FV/1 · 200,00 PLN"])
        XCTAssertEqual(beta.invoices.first?.url, "https://qr.ksef.mf.gov.pl/invoice/2222222222/01-03-2026/hash_-")
        XCTAssertEqual(beta.invoices.map(\.excludable), [true, true])
        XCTAssertEqual(beta.invoices.map(\.excluded), [false, false])
        XCTAssertTrue(beta.invoices.allSatisfy { $0.id.hasPrefix("2222222222-") })
        let client = try XCTUnwrap(year.clients.first)
        XCTAssertEqual(client.invoices.map(\.text), ["02.04.2026 · FS/2 · 5,00 PLN · Kor", "01.04.2026 · FS/1 · 20,00 PLN"])
        XCTAssertEqual(client.invoices.map(\.url), [nil, "https://qr.ksef.mf.gov.pl/invoice/5265877635/01-04-2026/klient"])
        XCTAssertEqual(client.invoices.map(\.excludable), [false, false])
    }

    func testYearsAndCoverage() throws {
        let entries = [line(.buyer, "2025-12-31", nip("1111111111", "Alfa"), net: 999), line(.buyer, "2026-01-02", nip("1111111111", "Alfa"), net: 1)]

        let both = load(try folder(entries, since: 2025))
        XCTAssertEqual(both.years.map(\.year), [2026, 2025])
        XCTAssertEqual(both.years[1].months.count, 12)
        XCTAssertEqual(both.years[1].suppliers.first?.amount, "999,00 PLN")
        XCTAssertEqual(load(try folder(entries, since: 2026)).years.map(\.year), [2026])
    }

    func testNotices() throws {
        let entries = [line(.buyer, "2026-01-02", nip("1111111111"), net: 1)]
        let pending = [("Podsumowanie w przygotowaniu — pierwsze pobranie z KSeF jeszcze się nie zakończyło.", SummaryTone.warning)]

        let waiting = load(try folder(entries, completeAt: nil))
        XCTAssertEqual(waiting.notices.map { [$0.text, "\($0.tone)"] }, pending.map { [$0.0, "\($0.1)"] })
        XCTAssertEqual(waiting.years, [])
        XCTAssertEqual(waiting.estimates, [])

        let current = try folder(entries)
        XCTAssertEqual(load(current).notices, [SummaryNotice(text: "Stan na 15.12 10:00", tone: .secondary)])

        let skipped = try folder(
            entries, skipped: [(.buyer, "2222222222-20260101-0123456789AB-CD"), (.seller, "2222222222-20260102-0123456789AB-CD")]
        )
        XCTAssertEqual(load(skipped).notices.last, SummaryNotice(text: "Pominięte faktury z nieprawidłowymi metadanymi: 2 (nie są wliczone).", tone: .warning))

        let duplicated = try folder(entries)
        let ledgerFile = duplicated.appendingPathComponent("ledger.jsonl")
        try Data((try text(ledgerFile) + text(ledgerFile)).utf8).write(to: ledgerFile)
        XCTAssertEqual(load(duplicated).notices.last, SummaryNotice(text: "Pominięte powtórzone wpisy w pliku ledger.jsonl: 1.", tone: .warning))

        XCTAssertEqual(
            load(current, salesProblem: "X").notices.last, SummaryNotice(text: "Nie pobrano faktur sprzedaży: X", tone: .warning)
        )

        let corrupt = try folder(entries + entries.map { line($0.subjectType, $0.issueDate, nip("1111111111"), net: 1) } + [line(.buyer, "2026-01-04", net: 1)])
        let corruptFile = corrupt.appendingPathComponent("ledger.jsonl")
        var lines = try text(corruptFile).split(separator: "\n").map(String.init)
        lines[2] = "{\"ksefNumber\":"
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: corruptFile)
        let unavailable = load(corrupt)
        XCTAssertEqual(unavailable.notices, [SummaryNotice(text: "Podsumowanie niedostępne: Uszkodzony plik ledger.jsonl, linia 3", tone: .error)])
        XCTAssertEqual(unavailable.years, [])
    }

    func testAnUnsummableAmountMakesTheSummaryUnavailable() throws {
        let dir = try folder([line(.buyer, "2026-01-02", nip("1111111111"), net: 1.005)])

        XCTAssertEqual(
            load(dir).notices, [SummaryNotice(text: "Podsumowanie niedostępne: Uszkodzony plik ledger.jsonl", tone: .error)]
        )
    }

    func testAnotherIdentityIsRefused() throws {
        let dir = try folder([line(.buyer, "2026-01-02", nip("1111111111"), net: 1)])
        try Data("{\"nip\":\"1111111111\",\"environment\":\"prod\"}\n".utf8).write(to: dir.appendingPathComponent("identity.json"))
        let before = try snapshot(dir)

        let content = load(dir)

        XCTAssertEqual(content.notices, [SummaryNotice(
            text: "Podsumowanie niedostępne: Folder faktur zawiera dane innego podatnika lub środowiska (NIP 1111111111, prod). "
                + "Wybierz inny folder w Ustawieniach.",
            tone: .error
        )])
        XCTAssertEqual(try snapshot(dir), before)
    }

    func testTheLoaderNeverWritesToTheFolder() throws {
        let dir = try folder([line(.buyer, "2026-01-02", nip("1111111111"), net: 1)])
        let ledgerFile = dir.appendingPathComponent("ledger.jsonl")
        let good = try text(ledgerFile)
        try Data((good + good + "{\"ksefNumber\":").utf8).write(to: ledgerFile)
        try Data("{\"nip\":\"5265877635\",\"environment\":\"prod\",\"formatVersion\":2}\n".utf8).write(to: dir.appendingPathComponent("identity.json"))
        let before = try snapshot(dir)

        let content = load(dir)

        XCTAssertEqual(content.years.first?.suppliers.first?.count, "1 faktura")
        XCTAssertEqual(content.notices.last?.text, "Pominięte powtórzone wpisy w pliku ledger.jsonl: 1.")
        XCTAssertEqual(try snapshot(dir), before)
    }

    func testHostileNamesAreDisplaySafe() throws {
        let hostile = "**x** [y](https://e.example)\u{202E}abc"
        let year = try XCTUnwrap(load(try folder([line(.buyer, "2026-01-02", nip("1111111111", hostile), net: 1)])).years.first)

        XCTAssertEqual(year.suppliers.first?.name, "**x** [y](https://e.example)abc")
    }

    func testANameWithNothingVisibleFallsBackToTheIdentifier() throws {
        let entries = [
            line(.buyer, "2026-01-02", nip("1111111111", "\u{200E}\u{200E}"), net: 2),
            line(.buyer, "2026-01-03", nip("2222222222", "\u{3164}"), net: 1),
            line(.seller, "2026-01-04", Party(type: "VatUe", id: "DE123", name: "\u{200E}"), net: 1),
        ]

        let year = try XCTUnwrap(load(try folder(entries)).years.first)

        XCTAssertEqual(year.suppliers.map(\.name), ["NIP 1111111111", "NIP 2222222222"])
        XCTAssertEqual(year.clients.map(\.name), ["VAT UE DE123"])
    }

    func testAnInvisibleNameDoesNotReplaceAnEarlierVisibleOne() throws {
        let entries = [
            line(.buyer, "2026-01-02", nip("1111111111", "Alfa"), net: 2),
            line(.buyer, "2026-01-03", nip("1111111111", "\u{200E}"), net: 1),
        ]

        XCTAssertEqual(try XCTUnwrap(load(try folder(entries)).years.first).suppliers.map(\.name), ["Alfa"])
    }

    func testInvoiceNumbersAreDisplaySafeAndShort() throws {
        let long = String(repeating: "A", count: 100)
        let entries = [
            line(.buyer, "2026-01-02", nip("1111111111"), net: 2, number: "\u{202E}FV/1\u{200E}"),
            line(.buyer, "2026-01-03", nip("1111111111"), net: 1, number: long),
        ]

        let invoices = try XCTUnwrap(load(try folder(entries)).years.first?.suppliers.first?.invoices)

        XCTAssertEqual(invoices[0].text, "03.01.2026 · \(String(repeating: "A", count: 59))… · 1,00 PLN")
        XCTAssertEqual(invoices[1].text, "02.01.2026 · FV/1 · 2,00 PLN")
    }

    func testInvoicesLabel() {
        XCTAssertEqual([1, 2, 4, 5, 12, 22, 25].map(invoicesLabel), ["faktura", "faktury", "faktury", "faktur", "faktur", "faktury", "faktur"])
    }

    func testTotalsRefuseAnAmountThatIsNotWholeGrosze() {
        var totals = Totals()

        XCTAssertTrue(totals.add(1000, "PLN"))
        XCTAssertFalse(totals.add(1.005, "PLN"))
        XCTAssertTrue(totals.add(0.01, "EUR"))

        XCTAssertEqual(totals, ["PLN": 100_000, "EUR": 1])
        XCTAssertEqual(formatTotals(totals), "1000,00 PLN + 0,01 EUR")
    }
}
