import XCTest
@testable import KsefCore

private let NOW = instant("2026-11-26T09:00:00Z")
private let FAR = "2099-01-01T00:00:00.000Z"

final class SalesSyncTests: XCTestCase {
    private var dataDir: URL!
    private var clock: FakeClock!
    private var downloads: Locked<[String]>!
    private var logs: Locked<[String]>!

    override func setUpWithError() throws {
        dataDir = try temporaryDirectory().appendingPathComponent("data")
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        clock = FakeClock(NOW)
        downloads = Locked([])
        logs = Locked([])
    }

    private func saleEntry(_ n: Int) throws -> LedgerEntry { try ledgerEntry(fakeInvoice(n).metadata, subject: .seller) }

    private func ledger(_ entries: [LedgerEntry]) throws -> Ledger {
        let ledger = try Ledger.open(dataDir: dataDir)
        for entry in entries { try ledger.add(entry) }
        return ledger
    }

    private func store(at moment: Date? = nil) throws -> Store {
        let at = moment ?? NOW
        return try Store.open(dataDir: dataDir, now: { at })
    }

    private func sync(
        _ ledger: Ledger, _ store: Store, tamper: Set<String> = [], stopAfter: Int? = nil,
        tokenValidUntil: String = FAR, nowValue: (@Sendable () -> Date)? = nil
    ) async -> SalesOutcome {
        let clock = clock!
        let downloads = downloads!
        let logs = logs!
        let xml = Dictionary(uniqueKeysWithValues: (1...12).map { (fakeInvoice($0).metadata.ksefNumber, fakeInvoice($0).xml) })
        return await syncSalesXml(
            ledger: ledger, store: store, tokenValidUntil: tokenValidUntil,
            download: { number in
                downloads.update { $0.append(number) }
                return tamper.contains(number) ? Data("tampered".utf8) : xml[number]!
            },
            now: nowValue ?? { clock.now }, sleep: { clock.sleep($0) },
            stopRequested: { stopAfter.map { downloads.value.count >= $0 } ?? false },
            log: { line in logs.update { $0.append(line) } }
        )
    }

    private func numbers(_ ns: [Int]) -> [String] { ns.map { fakeInvoice($0).metadata.ksefNumber } }

    private func salesIndex() throws -> [String] {
        try text(dataDir.appendingPathComponent("sales-index.jsonl")).split(separator: "\n").map(String.init)
    }

    private func expectedLine(_ n: Int, savedAt: Date) -> String {
        let m = fakeInvoice(n).metadata
        return "{\"ksefNumber\":\"\(m.ksefNumber)\",\"invoiceNumber\":\"FV/\(n)\",\"issueDate\":\"2026-11-20\",\"buyerType\":\"Nip\","
            + "\"buyerId\":\"2222222222\",\"buyerName\":\"Nabywca \(n)\",\"grossAmount\":\(100 * n).5,\"currency\":\"PLN\","
            + "\"permanentStorageDate\":\"\(m.permanentStorageDate)\",\"invoiceHash\":\"\(m.invoiceHash)\","
            + "\"file\":\"sales/2026/11/\(m.ksefNumber).xml\",\"savedAt\":\"\(KsefTime.iso(savedAt))\"}"
    }

    func testDownloadsMissingSalesOldestFirst() async throws {
        let entries = [try saleEntry(3), try saleEntry(1), try saleEntry(2)]
        let ledger = try ledger(entries)
        let before = try store(at: instant("2026-11-26T08:30:00Z"))
        try before.saveSale(entries[2], xml: fakeInvoice(2).xml)
        let existing = try salesIndex()

        let outcome = await sync(ledger, try store())

        XCTAssertEqual(outcome, SalesOutcome(saved: 2, problem: nil))
        XCTAssertEqual(downloads.value, numbers([1, 3]))
        for n in [1, 2, 3] {
            let number = fakeInvoice(n).metadata.ksefNumber
            XCTAssertEqual(try Data(contentsOf: dataDir.appendingPathComponent("sales/2026/11/\(number).xml")), fakeInvoice(n).xml)
        }
        XCTAssertEqual(try salesIndex(), existing + [expectedLine(1, savedAt: NOW), expectedLine(3, savedAt: NOW)])
        XCTAssertEqual(clock.sleeps, [4000])
        XCTAssertEqual(logs.value, [])
    }

    func testTheFirstSaleWaitsOutTheSpacingAfterTheLastDownloadOfThePurchaseStep() async throws {
        let ledger = try ledger([try saleEntry(1)])
        try store(at: NOW.addingTimeInterval(-1)).saveInvoice(fakeInvoice(11).metadata, xml: fakeInvoice(11).xml)

        let outcome = await sync(ledger, try store())

        XCTAssertEqual(outcome, SalesOutcome(saved: 1, problem: nil))
        XCTAssertEqual(clock.sleeps, [3000])
    }

    func testANextCallFindsNothingLeft() async throws {
        let ledger = try ledger([try saleEntry(1)])
        _ = await sync(ledger, try store())
        downloads.value = []

        let outcome = await sync(ledger, try store())

        XCTAssertEqual(outcome, SalesOutcome(saved: 0, problem: nil))
        XCTAssertEqual(downloads.value, [])
    }

    func testPurchasesAreNotCandidates() async throws {
        let purchase = try ledgerEntry(fakeInvoice(1).metadata, subject: .buyer)
        let ledger = try ledger([purchase])

        let outcome = await sync(ledger, try store())

        XCTAssertEqual(outcome, SalesOutcome(saved: 0, problem: nil))
        XCTAssertEqual(downloads.value, [])
        XCTAssertFalse(exists(dataDir.appendingPathComponent("sales")))
    }

    func testALedgerLineWithoutAHashIsNotACandidate() async throws {
        var entry = try saleEntry(1)
        entry.invoiceHash = nil
        let ledger = try ledger([entry])

        _ = await sync(ledger, try store())

        XCTAssertEqual(downloads.value, [])
    }

    func testTheCeilingCountsBothIndexes() async throws {
        let sales = try (1...10).map { try saleEntry($0) }
        let ledger = try ledger(sales)
        let recent = instant("2026-11-26T08:30:00Z")
        let earlier = try store(at: instant("2026-11-26T06:30:00Z"))
        let past = try store(at: recent)
        try earlier.saveInvoice(fakeInvoice(11).metadata, xml: fakeInvoice(11).xml)
        for n in 1...20 { try past.saveInvoice(fakeInvoice(100 + n).metadata, xml: Data("x\(n)".utf8)) }
        try past.saveSale(try saleEntry(12), xml: fakeInvoice(12).xml)
        for n in 13...16 { try past.saveSale(try ledgerEntry(fakeInvoice(100 + n).metadata, subject: .seller), xml: Data("y\(n)".utf8)) }

        let outcome = await sync(ledger, try store())

        XCTAssertEqual(try store().savedSince(NOW.addingTimeInterval(-3600)), 30)
        XCTAssertEqual(outcome, SalesOutcome(saved: 5, problem: nil))
        XCTAssertEqual(downloads.value, numbers([1, 2, 3, 4, 5]))
        XCTAssertEqual(logs.value, [])
    }

    private func mismatch(_ n: Int) -> String { "Skrót pobranej faktury \(fakeInvoice(n).metadata.ksefNumber) nie zgadza się z metadanymi KSeF" }

    func testAHashMismatchIsSkippedAndTheFirstOneIsReported() async throws {
        let ledger = try ledger([try saleEntry(1), try saleEntry(2), try saleEntry(3), try saleEntry(4)])

        let outcome = await sync(ledger, try store(), tamper: Set(numbers([1, 3])))

        XCTAssertEqual(outcome, SalesOutcome(saved: 2, problem: mismatch(1)))
        XCTAssertEqual(downloads.value, numbers([1, 2, 3, 4]))
        XCTAssertEqual(try salesIndex().count, 2)
        XCTAssertFalse(exists(dataDir.appendingPathComponent("sales/2026/11/\(numbers([1])[0]).xml")))
        XCTAssertEqual(logs.value, ["sales skipped \(quoted(numbers([1])[0])): \(mismatch(1))", "sales skipped \(quoted(numbers([3])[0])): \(mismatch(3))"])

        downloads.value = []
        let retry = await sync(ledger, try store())
        XCTAssertEqual(retry, SalesOutcome(saved: 2, problem: nil))
        XCTAssertEqual(downloads.value, numbers([1, 3]))
    }

    func testTheStepStopsAfterThreeFailuresInOneRun() async throws {
        let ledger = try ledger((1...6).map { try saleEntry($0) })

        let outcome = await sync(ledger, try store(), tamper: Set(numbers([1, 2, 3, 4])))

        XCTAssertEqual(outcome, SalesOutcome(saved: 0, problem: mismatch(1)))
        XCTAssertEqual(downloads.value, numbers([1, 2, 3]))
    }

    private func failing(_ ledger: Ledger, _ errors: [Int: any Error]) async throws -> SalesOutcome {
        let clock = clock!
        let downloads = downloads!
        let order = ledger.entries.map(\.ksefNumber).sorted()
        return await syncSalesXml(
            ledger: ledger, store: try store(), tokenValidUntil: FAR,
            download: { number in
                downloads.update { $0.append(number) }
                let n = order.firstIndex(of: number)! + 1
                if let error = errors[n] { throw error }
                return fakeInvoice(n).xml
            },
            now: { clock.now }, sleep: { clock.sleep($0) }, stopRequested: { false }, log: { _ in }
        )
    }

    private func apiError(_ status: Int) -> KsefApiError { KsefApiError(status: status, method: "GET", path: "/invoices/ksef/x", body: "b") }

    func testAnApiRejectionOtherThanAuthenticationOrRateLimitIsSkipped() async throws {
        let ledger = try ledger([try saleEntry(1), try saleEntry(2), try saleEntry(3)])

        let outcome = try await failing(ledger, [1: apiError(404), 2: apiError(400)])

        XCTAssertEqual(outcome.saved, 1)
        XCTAssertEqual(outcome.problem, apiError(404).errorDescription)
        XCTAssertEqual(downloads.value.count, 3)
    }

    func testAServerErrorOrAnExpiredTokenStopsTheStepAtOnce() async throws {
        for status in [500, 503, 401] {
            downloads.value = []
            let dir = try temporaryDirectory().appendingPathComponent("data-\(status)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let local = try Ledger.open(dataDir: dir)
            for n in 1...3 { try local.add(try saleEntry(n)) }
            let clock = clock!
            let downloads = downloads!
            let (first, second, error) = (numbers([1])[0], numbers([2])[0], apiError(status))

            let outcome = await syncSalesXml(
                ledger: local, store: try Store.open(dataDir: dir, now: { NOW }), tokenValidUntil: FAR,
                download: { number in
                    downloads.update { $0.append(number) }
                    if number == second { throw error }
                    return fakeInvoice(number == first ? 1 : 3).xml
                },
                now: { clock.now }, sleep: { clock.sleep($0) }, stopRequested: { false }, log: { _ in }
            )

            XCTAssertEqual(outcome, SalesOutcome(saved: 1, problem: error.errorDescription), "status \(status)")
            XCTAssertEqual(downloads.value.count, 2, "status \(status)")
        }
    }

    func testANetworkErrorAfterASkippedInvoiceStillReportsTheFirstProblem() async throws {
        let ledger = try ledger([try saleEntry(1), try saleEntry(2)])

        let outcome = try await failing(ledger, [1: apiError(404), 2: KsefError("Brak połączenia z KSeF: x")])

        XCTAssertEqual(outcome, SalesOutcome(saved: 0, problem: apiError(404).errorDescription))
        XCTAssertEqual(downloads.value.count, 2)
    }

    func testADownloadErrorStopsAndIsReported() async throws {
        let ledger = try ledger([try saleEntry(1)])
        let clock = clock!
        let outcome = await syncSalesXml(
            ledger: ledger, store: try store(), tokenValidUntil: FAR, download: { _ in throw KsefError("Brak połączenia z KSeF: x") },
            now: { clock.now }, sleep: { clock.sleep($0) }, stopRequested: { false }, log: { _ in }
        )

        XCTAssertEqual(outcome, SalesOutcome(saved: 0, problem: "Brak połączenia z KSeF: x"))
    }

    func testARateLimitStopsTheStepQuietlyAndTheNextCallContinues() async throws {
        let ledger = try ledger([try saleEntry(1), try saleEntry(2)])
        let clock = clock!
        let logs = logs!
        let second = fakeInvoice(2).metadata.ksefNumber
        let limited = Locked(true)

        func attempt() async throws -> SalesOutcome {
            await syncSalesXml(
                ledger: ledger, store: try store(), tokenValidUntil: FAR,
                download: { number in
                    if number == second, limited.value { throw RateLimitError(retryAfterSeconds: 900) }
                    return fakeInvoice(number == second ? 2 : 1).xml
                },
                now: { clock.now }, sleep: { clock.sleep($0) }, stopRequested: { false },
                log: { line in logs.update { $0.append(line) } }
            )
        }

        let outcome = try await attempt()

        XCTAssertEqual(outcome, SalesOutcome(saved: 1, problem: nil))
        XCTAssertEqual(logs.value, ["sales download stopped: rate limited"])
        XCTAssertEqual(try salesIndex().count, 1)

        limited.value = false
        let next = try await attempt()
        XCTAssertEqual(next, SalesOutcome(saved: 1, problem: nil))
        XCTAssertEqual(try salesIndex().count, 2)
    }

    func testAQuitStopsTheSalesStep() async throws {
        let ledger = try ledger([try saleEntry(1), try saleEntry(2), try saleEntry(3)])

        let outcome = await sync(ledger, try store(), stopAfter: 1)

        XCTAssertEqual(outcome, SalesOutcome(saved: 1, problem: nil))
        XCTAssertEqual(downloads.value, numbers([1]))
    }

    func testAQuitBeforeTheFirstDownloadDownloadsNothing() async throws {
        let outcome = await sync(try ledger([try saleEntry(1)]), try store(), stopAfter: 0)

        XCTAssertEqual(outcome, SalesOutcome(saved: 0, problem: nil))
        XCTAssertEqual(downloads.value, [])
    }

    func testAnAccessTokenCloseToExpiryStopsQuietly() async throws {
        let ledger = try ledger([try saleEntry(1)])

        let outcome = await sync(ledger, try store(), tokenValidUntil: KsefTime.iso(NOW.addingTimeInterval(30)))

        XCTAssertEqual(outcome, SalesOutcome(saved: 0, problem: nil))
        XCTAssertEqual(downloads.value, [])
    }

    func testALedgerLineWithAnUnsafeNumberOrDateIsSkipped() async throws {
        var badNumber = try saleEntry(1)
        badNumber = LedgerEntry(
            ksefNumber: "../../x", subjectType: .seller, issueDate: "2026-11-20", invoiceType: "Vat", currency: "PLN", netAmount: 1,
            grossAmount: 1, vatAmount: 0, invoiceHash: badNumber.invoiceHash
        )
        var badDate = try saleEntry(2)
        badDate = LedgerEntry(
            ksefNumber: badDate.ksefNumber, subjectType: .seller, issueDate: "2026/../..", invoiceType: "Vat", currency: "PLN", netAmount: 1,
            grossAmount: 1, vatAmount: 0, invoiceHash: badDate.invoiceHash
        )
        let ledger = try ledger([badNumber, badDate, try saleEntry(3)])

        let outcome = await sync(ledger, try store())

        XCTAssertEqual(outcome, SalesOutcome(saved: 1, problem: nil))
        XCTAssertEqual(downloads.value, numbers([3]))
        XCTAssertEqual(logs.value.count, 2)
        XCTAssertTrue(logs.value[0].hasPrefix("sales skipped \"../../x\": "))
        XCTAssertTrue(logs.value[1].hasPrefix("sales skipped \"\(badDate.ksefNumber)\": "))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: dataDir.path)), ["ledger.jsonl", "sales", "sales-index.jsonl"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dataDir.appendingPathComponent("sales/2026/11").path), [numbers([3])[0] + ".xml"])
    }

    func testACorruptSalesIndexStopsTheStepWithAProblem() async throws {
        let ledger = try ledger([try saleEntry(1)])
        try Data("{\"ksefNumber\":\"x\"}\n".utf8).write(to: dataDir.appendingPathComponent("sales-index.jsonl"))

        let outcome = await sync(ledger, try store())

        XCTAssertEqual(outcome.saved, 0)
        XCTAssertEqual(outcome.problem, "Uszkodzony plik sales-index.jsonl, linia 1")
        XCTAssertEqual(downloads.value, [])
    }

    func testSalesIndexLoadsItsExactShape() throws {
        let m = fakeInvoice(1).metadata
        let line = expectedLine(1, savedAt: NOW)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        try Data((line + "\n").utf8).write(to: dataDir.appendingPathComponent("sales-index.jsonl"))

        let lines: JsonLines<SalesIndexEntry>? = try readJsonLines(
            dataDir.appendingPathComponent("sales-index.jsonl"), name: "sales-index.jsonl", key: \.ksefNumber, truncate: false
        )

        let entry = try XCTUnwrap(lines?.items.first)
        XCTAssertEqual(entry.ksefNumber, m.ksefNumber)
        XCTAssertEqual(entry.buyerType, "Nip")
        XCTAssertEqual(entry.buyerId, "2222222222")
        XCTAssertEqual(entry.buyerName, "Nabywca 1")
        XCTAssertEqual(entry.grossAmount, 100.5)
        XCTAssertEqual(entry.file, "sales/2026/11/\(m.ksefNumber).xml")
        XCTAssertEqual(entry.jsonLine, line + "\n")
    }

    func testSalesIndexToleratesUnknownKeysAndMissingBuyerKeys() throws {
        let line = "{\"ksefNumber\":\"k\",\"extra\":{\"a\":[1]},\"invoiceNumber\":\"FV/1\",\"issueDate\":\"2026-11-20\",\"buyerType\":\"None\","
            + "\"grossAmount\":1,\"currency\":\"PLN\",\"permanentStorageDate\":\"p\",\"invoiceHash\":\"h\",\"file\":\"f\",\"savedAt\":\"s\"}"

        let entry = try JSONDecoder().decode(SalesIndexEntry.self, from: Data(line.utf8))

        XCTAssertNil(entry.buyerId)
        XCTAssertNil(entry.buyerName)
        XCTAssertEqual(entry.jsonLine, "{\"ksefNumber\":\"k\",\"invoiceNumber\":\"FV/1\",\"issueDate\":\"2026-11-20\",\"buyerType\":\"None\","
            + "\"grossAmount\":1,\"currency\":\"PLN\",\"permanentStorageDate\":\"p\",\"invoiceHash\":\"h\",\"file\":\"f\",\"savedAt\":\"s\"}\n")
    }

    func testASaleWithoutABuyerIsStoredAsNone() async throws {
        var invoice = fakeInvoice(1).metadata
        invoice.buyer = nil
        let ledger = try ledger([try ledgerEntry(invoice, subject: .seller)])

        _ = await sync(ledger, try store())

        let entry = try JSONDecoder().decode(SalesIndexEntry.self, from: Data(try salesIndex()[0].utf8))
        XCTAssertEqual(entry.buyerType, "None")
        XCTAssertNil(entry.buyerId)
    }
}
