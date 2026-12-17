import XCTest
@testable import KsefCore

private let NOW = instant("2026-12-15T10:00:00Z")
private let nbsp = "\u{a0}"
private let HASH = String(repeating: "h", count: 43) + "="

private struct Party {
    var type: String?
    var id: String?
    var name: String?
}

private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

final class SummaryTests: XCTestCase {
    private var counter = 0

    private func line(
        _ subject: Subject, _ date: String, _ party: Party? = nil, net: Double, vat: Double = 0, currency: String = "PLN",
        type: String = "Vat", number: String? = nil, hash: String? = HASH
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

    private func load(
        _ dir: URL, now: Date = NOW, salesProblem: String? = nil, ledgerProblem: String? = nil, exclusions: URL? = nil, period: VatPeriod = .monthly,
        permille: Int? = 120
    ) -> SummaryContent {
        var settings = settings(dir)
        (settings.vatPeriod, settings.ryczaltRatePermille) = (period, permille)
        return loadSummary(settings: settings, now: now, exclusionsURL: exclusions, salesProblem: salesProblem, ledgerProblem: ledgerProblem)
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
            line(.buyer, "2026-03-01", nip("2222222222", "Beta Sp. z o.o."), net: 300, number: "FV/2", hash: String(repeating: "h", count: 40) + "/+x="),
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

        XCTAssertEqual(
            year.suppliers.map(\.name), ["Beta Sp. z o.o.", "Alfa", "Kontrahent nieznany", "NIP 3333333333", "Delta", "Pozostali dostawcy"]
        )
        XCTAssertEqual(year.suppliers.map(\.identifier), ["NIP 2222222222", "NIP 1111111111", nil, nil, "NIP 4444444444", nil])
        XCTAssertEqual(
            year.suppliers.map(\.amount), ["500,00 PLN", "300,00 PLN", "50,00 PLN", "40,00 PLN", "0,00 PLN + 1000,00 EUR", "0,00 PLN"]
        )
        XCTAssertEqual(year.suppliers.map(\.count), ["2 faktury", "1 faktura", "1 faktura", "1 faktura", "1 faktura", "2 faktury"])
        XCTAssertEqual(year.clients.map(\.name), ["Kunde GmbH", "Inny", "Nabywcy bez identyfikatora"])
        XCTAssertEqual(year.clients.map(\.identifier), ["VAT UE DE123", "Identyfikator X1", nil])
        XCTAssertEqual(year.clients.map(\.count), ["1 faktura", "1 faktura", "2 faktury"])
    }

    func testTopListsEndWithARemainderRowHoldingEveryOtherInvoice() throws {
        var entries = (1...6).map { line(.buyer, "2026-03-0\($0)", nip("100000000\($0)", "Dostawca \($0)"), net: Double(10 * $0)) }
        entries.append(line(.buyer, "2026-04-01", nip("1000000001", "Dostawca 1"), net: 1, number: "FV/KONIEC"))

        let year = try XCTUnwrap(load(try folder(entries)).years.first)

        XCTAssertEqual(year.suppliers.map(\.name), ["Dostawca 6", "Dostawca 5", "Dostawca 4", "Dostawca 3", "Dostawca 2", "Pozostali dostawcy"])
        let rest = try XCTUnwrap(year.suppliers.last)
        XCTAssertNil(rest.identifier)
        XCTAssertEqual(rest.amount, "11,00 PLN")
        XCTAssertEqual(rest.count, "2 faktury")
        XCTAssertEqual(rest.invoices.map(\.text), ["01.04.2026 · FV/KONIEC", "01.03.2026 · FV/1"])
        XCTAssertEqual(rest.invoices.map(\.amount), ["1,00 PLN", "10,00 PLN"])
        XCTAssertEqual(rest.invoices.map(\.excludable), [true, true])
    }

    func testTheRemainderRowIsAbsentWhenNothingRemainsAndNamesClientsApart() throws {
        let five = (1...5).map { line(.buyer, "2026-03-0\($0)", nip("100000000\($0)", "Dostawca \($0)"), net: Double($0)) }
        let clients = (1...6).map { line(.seller, "2026-03-0\($0)", nip("200000000\($0)", "Klient \($0)"), net: Double($0)) }

        let year = try XCTUnwrap(load(try folder(five + clients)).years.first)

        XCTAssertEqual(year.suppliers.count, 5)
        XCTAssertEqual(year.clients.map(\.name).last, "Pozostali klienci")
        XCTAssertEqual(year.clients.last?.invoices.map(\.excludable), [false])
    }

    func testAPurchaseWithNoNetAmountIsStillReachableForExclusion() throws {
        var entries = (1...6).map { line(.buyer, "2026-12-0\($0)", nip("100000000\($0)", "Dostawca \($0)"), net: Double(100 * $0)) }
        let stranger = line(.buyer, "2026-12-07", nip("9999999999", "Obcy"), net: 0, vat: 23)
        entries.append(stranger)
        let dir = try folder(entries)
        let file = try exclusionsFile()

        let before = load(dir, exclusions: file)
        let row = try XCTUnwrap(before.years.first?.suppliers.last?.invoices.first { $0.id == stranger.ksefNumber })
        XCTAssertTrue(row.excludable)
        XCTAssertEqual(before.years.first?.suppliers.last?.name, "Pozostali dostawcy")
        XCTAssertEqual(before.estimates[0].lines[0], vatLine("0,00 PLN", "23,00 PLN", "nadwyżka naliczonego 23,00 PLN"))

        try setEstimateExclusion(stranger.ksefNumber, excluded: true, url: file)
        let after = load(dir, exclusions: file)

        XCTAssertEqual(after.estimates[0].lines[0], vatLine("0,00 PLN", "0,00 PLN", "do zapłaty 0,00 PLN"))
        XCTAssertEqual(after.years.first?.suppliers.last?.invoices.first { $0.id == stranger.ksefNumber }?.excluded, true)
    }

    func testPartiesWithTheSameNameAndTotalKeepAStableOrder() throws {
        let entries = (1...7).map { line(.buyer, "2026-03-0\($0)", nip("300000000\($0)", "Taki sam"), net: 10) }
        var generator = SplitMix(seed: 7)
        var seen: Set<[String]> = []

        for _ in 0..<20 {
            let dir = try folder(entries.shuffled(using: &generator))
            let suppliers = try XCTUnwrap(load(dir).years.first).suppliers
            seen.insert(suppliers.dropLast().map(\.id))
            XCTAssertEqual(suppliers.last?.invoices.map(\.id), [entries[6].ksefNumber, entries[5].ksefNumber])
        }

        XCTAssertEqual(seen, [(1...5).map { "Nip 300000000\($0)" }])
    }

    func testPartyRowsListTheirInvoicesWithLinks() throws {
        let entries = supplierEntries() + [
            line(.seller, "2026-04-01", Party(type: "Nip", id: "6666666666", name: "Klient"), net: 20, number: "FS/1", hash: String(repeating: "k", count: 43) + "="),
            line(.seller, "2026-04-02", Party(type: "Nip", id: "6666666666", name: "Klient"), net: 5, type: "Kor", number: "FS/2", hash: nil),
        ]

        let year = try XCTUnwrap(load(try folder(entries)).years.first)

        let beta = try XCTUnwrap(year.suppliers.first)
        XCTAssertEqual(beta.invoices.map(\.text), ["01.03.2026 · FV/2", "01.02.2026 · FV/1"])
        XCTAssertEqual(beta.invoices.map(\.amount), ["300,00 PLN", "200,00 PLN"])
        XCTAssertEqual(beta.invoices.first?.url, "https://qr.ksef.mf.gov.pl/invoice/2222222222/01-03-2026/\(String(repeating: "h", count: 40))_-x")
        XCTAssertEqual(beta.invoices.map(\.excludable), [true, true])
        XCTAssertEqual(beta.invoices.map(\.excluded), [false, false])
        XCTAssertTrue(beta.invoices.allSatisfy { $0.id.hasPrefix("2222222222-") })
        let client = try XCTUnwrap(year.clients.first)
        XCTAssertEqual(client.invoices.map(\.text), ["02.04.2026 · FS/2 · Kor", "01.04.2026 · FS/1"])
        XCTAssertEqual(client.invoices.map(\.amount), ["5,00 PLN", "20,00 PLN"])
        XCTAssertEqual(client.invoices.map(\.url), [nil, "https://qr.ksef.mf.gov.pl/invoice/5265877635/01-04-2026/\(String(repeating: "k", count: 43))"])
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
        XCTAssertEqual(
            load(try folder(entries, completeAt: nil), ledgerProblem: "X").notices.map(\.text),
            [pending[0].0, "Podsumowanie nie zostało zaktualizowane: X"], "the pending content explains why it stays pending"
        )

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

        XCTAssertEqual(
            load(current, salesProblem: "S", ledgerProblem: "X").notices.suffix(2),
            [
                SummaryNotice(text: "Nie pobrano faktur sprzedaży: S", tone: .warning),
                SummaryNotice(text: "Podsumowanie nie zostało zaktualizowane: X", tone: .warning),
            ]
        )
        XCTAssertEqual(
            load(current, ledgerProblem: "a\u{202E}b\nc").notices.last,
            SummaryNotice(text: "Podsumowanie nie zostało zaktualizowane: ab c", tone: .warning)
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

    func testAnOverflowingLedgerSumMakesTheSummaryUnavailableInsteadOfCrashing() throws {
        let maximal = 9_999_999_999.99
        let dir = try temporaryDirectory()
        let ledger = try Ledger.open(dataDir: dir)
        for _ in 0..<9_300 { try ledger.add(line(.seller, "2026-12-02", nip("1111111111"), net: maximal)) }
        try ledger.setSince(2026)
        try ledger.writeCompleteAt(instant("2026-12-15T09:00:00Z"))

        let content = load(dir, permille: 1000)

        XCTAssertEqual(content.notices, [SummaryNotice(text: "Podsumowanie niedostępne: Uszkodzony plik ledger.jsonl", tone: .error)])
        XCTAssertEqual(content.estimates, [])
        XCTAssertEqual(content.years, [])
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
        XCTAssertEqual(year.suppliers.map(\.identifier) + year.clients.map(\.identifier), [nil, nil, nil], "the identifier is shown once")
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

        XCTAssertEqual(invoices[0].text, "03.01.2026 · \(String(repeating: "A", count: 59))…")
        XCTAssertEqual(invoices[0].amount, "1,00 PLN")
        XCTAssertEqual(invoices[1].text, "02.01.2026 · FV/1")
        XCTAssertEqual(invoices[1].amount, "2,00 PLN")
    }

    func testANumberCannotFakeTheAmount() throws {
        let fake = "FV · 12,00 PLN " + String(repeating: "9", count: 50)
        let entries = [line(.buyer, "2026-01-02", nip("1111111111"), net: 300, number: fake)]

        let row = try XCTUnwrap(load(try folder(entries)).years.first?.suppliers.first?.invoices.first)

        XCTAssertEqual(row.amount, "300,00 PLN")
        XCTAssertTrue(row.text.hasPrefix("02.01.2026 · FV · 12,00 PLN "))
        XCTAssertFalse(row.text.contains("300,00"))
    }

    func testOnlyCheckedValuesMakeALink() throws {
        let valid = String(repeating: "A", count: 43) + "="
        let hashes = [valid, "../../x?y#z", String(repeating: "A", count: 43), String(repeating: "A", count: 44) + "=", nil]
        var entries = hashes.map { line(.buyer, "2026-01-02", nip("1111111111"), net: 1, hash: $0) }
        entries.append(line(.buyer, "2026-01-03\u{202E}x", nip("1111111111"), net: 1, hash: valid))
        entries.append(line(.buyer, "2026-1-4", nip("1111111111"), net: 1, hash: valid))

        let rows = try XCTUnwrap(load(try folder(entries)).years.first?.suppliers.first?.invoices)

        let byNumber = Dictionary(uniqueKeysWithValues: rows.map { ($0.text.split(separator: "·")[1].trimmingCharacters(in: .whitespaces), $0.url) })
        XCTAssertEqual(rows.compactMap(\.url), ["https://qr.ksef.mf.gov.pl/invoice/1111111111/02-01-2026/\(String(repeating: "A", count: 43))"])
        XCTAssertEqual(byNumber.count, 7)
        XCTAssertFalse(rows.contains { $0.text.contains("\u{202E}") })
        XCTAssertTrue(rows.contains { $0.text.hasPrefix("2026-01-03x · ") })
    }

    func testACurrencyIsShownAsIsOnlyWhenItIsThreeCapitals() throws {
        let entries = [
            line(.buyer, "2026-01-02", nip("1111111111", "A"), net: 10, currency: "\u{202E}EUR"),
            line(.buyer, "2026-01-03", nip("2222222222", "B"), net: 20, currency: "gbp"),
            line(.buyer, "2026-01-04", nip("3333333333", "C"), net: 30, currency: "\u{200E}"),
            line(.buyer, "2026-01-05", nip("4444444444", "D"), net: 40, currency: "DOLARY **x**"),
            line(.buyer, "2026-01-06", nip("6666666666", "F"), net: 60, currency: "\u{200E}PLN"),
            line(.buyer, "2026-01-07", nip("7777777777", "G"), net: 70, currency: ""),
            line(.seller, "2026-01-08", nip("5555555555", "E"), net: 50, currency: "USD"),
        ]

        let content = load(try folder(entries))
        let year = try XCTUnwrap(content.years.first)

        let shown = year.suppliers.flatMap { [$0.amount] + $0.invoices.map(\.amount) } + year.months[0].expenses
        XCTAssertFalse(shown.joined().contains("\u{202E}") || shown.joined().contains("\u{200E}"))
        XCTAssertEqual(year.months[0].expenses, ["0,00 PLN", "+ 70,00 ?", "+ 40,00 ?", "+ 20,00 ?", "+ 30,00 ?", "+ 60,00 ?", "+ 10,00 ?"])
        XCTAssertEqual(year.suppliers.count, 6)
        XCTAssertTrue(year.suppliers.allSatisfy { $0.amount.hasPrefix("0,00 PLN + ") && $0.amount.hasSuffix(",00 ?") })
        XCTAssertEqual(Set(year.suppliers.flatMap { $0.invoices.map(\.amount) }), ["10,00 ?", "20,00 ?", "30,00 ?", "40,00 ?", "60,00 ?", "70,00 ?"])
        XCTAssertEqual(year.months[0].incomes, ["0,00 PLN", "+ 50,00 USD"])
    }

    func testTheCurrencyTextIsTheCodeOnlyForThreeCapitals() {
        XCTAssertEqual(["PLN", "EUR", "USD"].map(currencyText), ["PLN", "EUR", "USD"])
        XCTAssertEqual(
            ["\u{200E}PLN", "pln", "Pln", "PL", "PLNN", "DOLARY **x**", "", "\u{202E}EUR", "PL N", "PLN\n"].map(currencyText),
            Array(repeating: "?", count: 10)
        )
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

    // MARK: estimates

    private let minus = "\u{2212}"
    private let times = "\u{d7}"

    private func vatLine(_ a: String, _ b: String, _ result: String) -> String { "VAT należny \(a) \(minus) VAT naliczony \(b) = \(result)" }

    private func estimateEntries() -> [LedgerEntry] {
        [
            line(.seller, "2026-12-02", net: 10000, vat: 2300),
            line(.seller, "2026-12-03", net: 1000, vat: 984.2, currency: "EUR"),
            line(.buyer, "2026-12-04", nip("1111111111", "Alfa"), net: 1000, vat: 230),
            line(.seller, "2026-11-05", net: 5000, vat: 1150),
        ]
    }

    func testMonthlyCards() throws {
        let cards = load(try folder(estimateEntries())).estimates

        XCTAssertEqual(cards.map(\.title), ["Grudzień 2026 (okres trwa)", "Listopad 2026"])
        XCTAssertEqual(cards[0].lines, [
            vatLine("3284,20 PLN", "230,00 PLN", "do zapłaty 3054,20 PLN"),
            "Ryczałt 12%: przychód netto 10\(nbsp)000,00 PLN \(times) 12% = 1200,00 PLN",
        ])
        XCTAssertEqual(cards[0].notes, ["Pominięte w ryczałcie: 1 faktura w innych walutach (1000,00 EUR)"])
        XCTAssertEqual(cards[1].lines, [
            vatLine("1150,00 PLN", "0,00 PLN", "do zapłaty 1150,00 PLN"),
            "Ryczałt 12%: przychód netto 5000,00 PLN \(times) 12% = 600,00 PLN",
        ])
        XCTAssertEqual(cards[1].notes, [])
    }

    func testQuarterlyCards() throws {
        let entries = [
            line(.seller, "2026-10-02", net: 1000, vat: 230),
            line(.seller, "2026-12-02", net: 2000, vat: 460),
            line(.buyer, "2026-11-04", nip("1111111111"), net: 100, vat: 23),
            line(.seller, "2026-07-02", net: 4000, vat: 920),
            line(.seller, "2026-09-30", net: 500, vat: 115),
            line(.seller, "2026-06-30", net: 9999, vat: 9999),
        ]

        let cards = load(try folder(entries), period: .quarterly).estimates

        XCTAssertEqual(cards.map(\.title), ["IV kwartał 2026 (okres trwa)", "III kwartał 2026"])
        XCTAssertEqual(cards[0].lines, [
            vatLine("690,00 PLN", "23,00 PLN", "do zapłaty 667,00 PLN"),
            "Ryczałt 12%: przychód netto 3000,00 PLN \(times) 12% = 360,00 PLN",
        ])
        XCTAssertEqual(cards[1].lines, [
            vatLine("1035,00 PLN", "0,00 PLN", "do zapłaty 1035,00 PLN"),
            "Ryczałt 12%: przychód netto 4500,00 PLN \(times) 12% = 540,00 PLN",
        ])
    }

    func testASurplusAndAHalfRate() throws {
        let surplus = load(try folder([line(.seller, "2026-12-02", net: 10, vat: 100), line(.buyer, "2026-12-03", nip("1111111111"), net: 10, vat: 200)]))
        XCTAssertEqual(surplus.estimates[0].lines[0], vatLine("100,00 PLN", "200,00 PLN", "nadwyżka naliczonego 100,00 PLN"))

        for (net, expected) in [(333.33, "28,33 PLN"), (1.00, "0,09 PLN"), (-50.0, "0,00 PLN")] {
            let dir = try folder([line(.seller, "2026-12-02", net: net)])
            XCTAssertEqual(
                load(dir, permille: 85).estimates[0].lines[1],
                "Ryczałt 8,5%: przychód netto \(formatAmount(net, "PLN")) \(times) 8,5% = \(expected)"
            )
        }
    }

    func testRyczaltRoundsHalfAwayFromZeroInWholeGrosze() throws {
        // 0,10 PLN at 8,5% is 0,0085 PLN; 0,70 PLN at 12,5% is 0,0875 PLN.
        XCTAssertEqual(load(try folder([line(.seller, "2026-12-02", net: 0.1)]), permille: 85).estimates[0].lines[1].suffix(10), "= 0,01 PLN")
        XCTAssertEqual(load(try folder([line(.seller, "2026-12-02", net: 0.7)]), permille: 125).estimates[0].lines[1].suffix(10), "= 0,09 PLN")
        XCTAssertEqual(load(try folder([line(.seller, "2026-12-02", net: 0.04)]), permille: 120).estimates[0].lines[1].suffix(10), "= 0,00 PLN")
    }

    func testNoRate() throws {
        let cards = load(try folder(estimateEntries()), permille: nil).estimates

        XCTAssertEqual(cards[0].lines[1], "Ryczałt: ustaw stawkę w Ustawieniach, aby zobaczyć szacunek.")
        XCTAssertEqual(cards[0].notes, [])
    }

    func testAdvanceNote() throws {
        let entries = [
            line(.seller, "2026-12-02", net: 100, type: "Zal"), line(.buyer, "2026-12-03", nip("1111111111"), net: 100, type: "KorRoz"),
            line(.seller, "2026-12-04", net: 100, type: "Kor"),
        ]

        let notes = load(try folder(entries)).estimates[0].notes

        XCTAssertEqual(notes, ["W tym okresie są faktury zaliczkowe lub rozliczeniowe (2) — kwoty mogą być policzone podwójnie."])
    }

    func testForeignNoteJoinsCurrencies() throws {
        let entries = [
            line(.seller, "2026-12-02", net: 1000, currency: "EUR"), line(.seller, "2026-12-03", net: 99, currency: "USD"),
            line(.buyer, "2026-12-04", nip("1111111111"), net: 5, currency: "CHF"),
        ]

        XCTAssertEqual(
            load(try folder(entries)).estimates[0].notes, ["Pominięte w ryczałcie: 2 faktury w innych walutach (1000,00 EUR + 99,00 USD)"]
        )
    }

    func testPreviousPeriodBeforeCoverage() throws {
        let january = instant("2027-01-10T10:00:00Z")
        let entries = [line(.seller, "2027-01-02", net: 100, vat: 23)]

        let uncovered = load(try folder(entries, completeAt: "2027-01-10T09:00:00Z", since: 2027), now: january).estimates
        XCTAssertEqual(uncovered.map(\.title), ["Styczeń 2027 (okres trwa)", "Grudzień 2026"])
        XCTAssertEqual(uncovered[1].lines, ["Brak danych za ten okres: podsumowanie obejmuje faktury od 1 stycznia 2027."])
        XCTAssertEqual(uncovered[1].notes, [])

        let covered = load(try folder(entries, completeAt: "2027-01-10T09:00:00Z", since: 2026), now: january).estimates
        XCTAssertEqual(covered[1].title, "Grudzień 2026")
        XCTAssertEqual(covered[1].lines, [vatLine("0,00 PLN", "0,00 PLN", "do zapłaty 0,00 PLN"), "Ryczałt 12%: przychód netto 0,00 PLN \(times) 12% = 0,00 PLN"])
    }

    func testAPreviousQuarterBeforeCoverageIsNamedAsSuch() throws {
        let entries = [line(.seller, "2027-01-02", net: 100)]

        let cards = load(try folder(entries, completeAt: "2027-01-10T09:00:00Z", since: 2027), now: instant("2027-01-10T10:00:00Z"), period: .quarterly).estimates

        XCTAssertEqual(cards.map(\.title), ["I kwartał 2027 (okres trwa)", "IV kwartał 2026"])
        XCTAssertEqual(cards[1].lines.count, 1)
    }

    func testNoEstimatesWhilePendingOrUnavailable() throws {
        XCTAssertEqual(load(try folder(estimateEntries(), completeAt: nil)).estimates, [])

        let dir = try folder(estimateEntries())
        try Data("{\"nip\":\"1111111111\",\"environment\":\"prod\"}\n".utf8).write(to: dir.appendingPathComponent("identity.json"))
        XCTAssertEqual(load(dir).estimates, [])
    }

    // MARK: exclusions

    private func exclusionsFile() throws -> URL { try temporaryDirectory().appendingPathComponent("estimate-exclusions.json") }

    func testExclusionsChangeOnlyTheEstimate() throws {
        let excludedLine = line(.buyer, "2026-12-05", nip("3333333333", "Gamma"), net: 400, vat: 100)
        let entries = estimateEntries() + [excludedLine]
        let dir = try folder(entries)
        let file = try exclusionsFile()
        let before = load(dir, exclusions: file)
        let yearLine = yearSummary(dataDir: dir, ledgerCompleted: true, now: NOW)

        try setEstimateExclusion(excludedLine.ksefNumber, excluded: true, url: file)
        let after = load(dir, exclusions: file)

        XCTAssertEqual(before.estimates[0].lines[0], vatLine("3284,20 PLN", "330,00 PLN", "do zapłaty 2954,20 PLN"))
        XCTAssertEqual(after.estimates[0].lines[0], vatLine("3284,20 PLN", "230,00 PLN", "do zapłaty 3054,20 PLN"))
        XCTAssertEqual(after.estimates[0].lines[1], before.estimates[0].lines[1])
        XCTAssertEqual(
            after.estimates[0].notes.last, "Pominięte przez Ciebie: 1 faktura zakupu — VAT naliczony 100,00 PLN nie jest wliczony."
        )
        XCTAssertEqual(after.estimates[1], before.estimates[1])
        let year = try XCTUnwrap(after.years.first)
        let december = year.months[11]
        XCTAssertEqual(december.inputVat, "330,00 PLN*")
        XCTAssertEqual(december.difference, formatAmount(2954.2, "PLN"))
        XCTAssertEqual(year.months[10].inputVat, "0,00 PLN")
        XCTAssertEqual(year.total.inputVat, "330,00 PLN*")
        XCTAssertEqual(year.captionNote, "* zawiera faktury pominięte w szacunku.")
        XCTAssertNil(try XCTUnwrap(before.years.first).captionNote)
        XCTAssertEqual(year.suppliers, try XCTUnwrap(before.years.first).suppliers.map { party in
            PartyRow(id: party.id, name: party.name, identifier: party.identifier, amount: party.amount, count: party.count,
                     invoices: party.invoices.map { InvoiceRow(id: $0.id, text: $0.text, amount: $0.amount, url: $0.url, excludable: $0.excludable, excluded: $0.id == excludedLine.ksefNumber) })
        })
        XCTAssertEqual(year.suppliers.flatMap(\.invoices).filter(\.excluded).map(\.id), [excludedLine.ksefNumber])
        XCTAssertEqual(yearSummary(dataDir: dir, ledgerCompleted: true, now: NOW), yearLine)
    }

    func testExclusionsNeverTouchSalesOrTheRyczalt() throws {
        let sale = line(.seller, "2026-12-05", net: 400, vat: 100)
        let dir = try folder([sale])
        let file = try exclusionsFile()
        try Data("{\"excluded\":[\"\(sale.ksefNumber)\"]}\n".utf8).write(to: file)

        let cards = load(dir, exclusions: file).estimates

        XCTAssertEqual(cards[0].lines[0], vatLine("100,00 PLN", "0,00 PLN", "do zapłaty 100,00 PLN"))
        XCTAssertEqual(cards[0].notes, [])
        XCTAssertNil(load(dir, exclusions: file).years.first?.captionNote)
        XCTAssertEqual(load(dir, exclusions: file).years.first?.clients.flatMap(\.invoices).map(\.excluded), [false])
    }

    func testExclusionsSurviveARebuild() throws {
        let purchase = line(.buyer, "2026-12-05", nip("3333333333", "Gamma"), net: 400, vat: 100)
        let dir = try temporaryDirectory()
        let v1 = String(try ledgerLineText(purchase).split(separator: ",\"permanentStorageDate\"")[0]) + "}\n"
        try Data(v1.utf8).write(to: dir.appendingPathComponent("ledger.jsonl"))
        try Data("{\"nip\":\"5265877635\",\"environment\":\"prod\"}\n".utf8).write(to: dir.appendingPathComponent("identity.json"))
        let file = try exclusionsFile()
        try setEstimateExclusion(purchase.ksefNumber, excluded: true, url: file)

        XCTAssertTrue(try upgradeLedgerFolder(dir, settings: settings(dir), since: 2025, log: { _ in }))
        let rebuilt = try Ledger.open(dataDir: dir)
        try rebuilt.add(purchase)
        try rebuilt.writeCompleteAt(instant("2026-12-15T09:00:00Z"))

        let content = load(dir, exclusions: file)

        XCTAssertEqual(content.estimates[0].lines[0], vatLine("0,00 PLN", "0,00 PLN", "do zapłaty 0,00 PLN"))
        XCTAssertEqual(content.years.first?.suppliers.first?.invoices.map(\.excluded), [true])
        XCTAssertTrue(exists(dir.appendingPathComponent("ledger-v1.jsonl")))
    }

    private func ledgerLineText(_ entry: LedgerEntry) throws -> String {
        let scratch = try temporaryDirectory()
        try Ledger.open(dataDir: scratch).add(entry)
        return try text(scratch.appendingPathComponent("ledger.jsonl"))
    }

    func testAnUnreadableExclusionListCountsEverything() throws {
        let purchase = line(.buyer, "2026-12-05", nip("3333333333", "Gamma"), net: 400, vat: 100)
        let dir = try folder([purchase])
        let file = try exclusionsFile()
        try Data("garbage".utf8).write(to: file)

        let content = load(dir, exclusions: file)

        XCTAssertEqual(
            content.notices.last,
            SummaryNotice(text: "Nie można odczytać listy pominiętych faktur — szacunek liczy wszystkie.", tone: .warning)
        )
        XCTAssertEqual(content.estimates[0].lines[0], vatLine("0,00 PLN", "100,00 PLN", "nadwyżka naliczonego 100,00 PLN"))
        XCTAssertEqual(content.years.first?.suppliers.first?.invoices.map(\.excluded), [false])
    }
}
