import XCTest
@testable import KsefCore

private let NOW = instant("2026-11-26T08:00:00Z")
private let HWM = "2026-11-26T07:00:00.1234567+00:00"
private let NUMBER = "5265877635-20261120-0123456789AB-CD"
private let SKIPPED = "5265877635-20261120-0123456789AB-CE"
private let LATER = "5265877635-20261120-0123456789AB-CF"
private let V1_LINE =
    "{\"ksefNumber\":\"\(NUMBER)\",\"subjectType\":\"Subject2\",\"issueDate\":\"2026-11-20\",\"invoiceType\":\"Vat\",\"currency\":\"PLN\","
    + "\"netAmount\":43.6,\"grossAmount\":53.63,\"vatAmount\":10.03}\n"
private let PINNED_LINE = String(V1_LINE.dropLast(2))
    + ",\"permanentStorageDate\":\"2026-11-20T09:00:00.1234567+00:00\",\"invoiceNumber\":\"FV/1\",\"invoiceHash\":\"hash\","
    + "\"counterpartyType\":\"Nip\",\"counterpartyId\":\"1111111111\",\"counterpartyName\":\"Sprzedawca\"}\n"

private func metadata(
    _ ksefNumber: String = NUMBER, issueDate: String = "2026-11-20", storedAt: String = "2026-11-20T09:00:00.1234567+00:00",
    net: Double? = 43.6, gross: Double = 53.63, vat: Double? = 10.03, type: String? = "Vat", buyer: Buyer? = nil
) -> InvoiceMetadata {
    InvoiceMetadata(
        ksefNumber: ksefNumber, invoiceNumber: "FV/1", issueDate: issueDate, permanentStorageDate: storedAt,
        seller: Seller(nip: "1111111111", name: "Sprzedawca"), grossAmount: gross, currency: "PLN", invoiceHash: "hash",
        netAmount: net, vatAmount: vat, invoiceType: type, buyer: buyer
    )
}

private func queries(
    _ windows: Locked<[Window]>, rateLimitedAt: Int? = nil, invoices: @escaping @Sendable (Window) -> [InvoiceMetadata] = { _ in [] }
) -> Query {
    { window, _ in
        let call = windows.update { listed in
            listed.append(window)
            return listed.count
        }
        if call == rateLimitedAt { throw RateLimitError(retryAfterSeconds: 900) }
        return MetadataPage(hasMore: false, isTruncated: false, permanentStorageHwmDate: window.to ?? HWM, invoices: invoices(window))
    }
}

final class LedgerTests: XCTestCase {
    private func sync(
        _ subject: Subject, _ ledger: Ledger, _ query: @escaping Query, year: Int = 2026, floorYear: Int? = nil,
        now: Date = NOW, log: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> SyncOutcome {
        try await syncLedger(subject, ledger: ledger, query: query, year: year, floorYear: floorYear, now: { now }, log: log)
    }

    func testGroszeAreExact() {
        XCTAssertEqual(grosze(43.6), 4360)
        XCTAssertEqual(grosze(-43.6), -4360)
        XCTAssertEqual(grosze(1234567.89), 123_456_789)
        XCTAssertEqual(grosze(9_999_999_999.99), 999_999_999_999)
        XCTAssertEqual(grosze(0.1)! + grosze(0.2)!, 30)
        XCTAssertEqual(grosze(0), 0)
        for invalid: Double in [1.005, .nan, .infinity, 1e10, -1e10] {
            XCTAssertNil(grosze(invalid), "\(invalid)")
        }
    }

    func testWritesTheLinePinnedInTheSpec() throws {
        let dir = try temporaryDirectory()
        let ledger = try Ledger.open(dataDir: dir)

        try ledger.add(ledgerEntry(metadata(), subject: .buyer))

        XCTAssertEqual(try text(dir.appendingPathComponent("ledger.jsonl")), PINNED_LINE)
    }

    func testASalesLineCarriesTheBuyer() throws {
        let tail = "\"invoiceHash\":\"hash\""
        let cases: [(Buyer?, String)] = [
            (Buyer(identifier: .init(type: "VatUe", value: "DE123456789"), name: "Kunde GmbH"),
             "\(tail),\"counterpartyType\":\"VatUe\",\"counterpartyId\":\"DE123456789\",\"counterpartyName\":\"Kunde GmbH\"}\n"),
            (Buyer(identifier: .init(type: "None", value: nil), name: nil), "\(tail),\"counterpartyType\":\"None\"}\n"),
            (nil, "\(tail)}\n"),
        ]
        for (buyer, expectedTail) in cases {
            let dir = try temporaryDirectory()
            let ledger = try Ledger.open(dataDir: dir)

            try ledger.add(ledgerEntry(metadata(buyer: buyer), subject: .seller))

            let line = try text(dir.appendingPathComponent("ledger.jsonl"))
            XCTAssertTrue(line.contains("\"subjectType\":\"Subject1\""))
            XCTAssertTrue(line.hasSuffix(expectedTail), line)
        }
    }

    func testReadsTheFrozenV1Line() throws {
        let dir = try temporaryDirectory()
        try Data(try ShapesFixture.load().ledgerLine.utf8).write(to: dir.appendingPathComponent("ledger.jsonl"))

        let entry = try XCTUnwrap(Ledger.open(dataDir: dir).entries.first)

        XCTAssertEqual(entry.ksefNumber, NUMBER)
        XCTAssertEqual(entry.netAmount, 43.6)
        for field in [entry.permanentStorageDate, entry.invoiceNumber, entry.invoiceHash, entry.counterpartyType, entry.counterpartyId, entry.counterpartyName] {
            XCTAssertNil(field)
        }
    }

    private var otherLine: String { PINNED_LINE.replacingOccurrences(of: NUMBER, with: LATER) }

    func testDuplicatesAreCountedOnce() throws {
        let dir = try temporaryDirectory()
        try Data((PINNED_LINE + PINNED_LINE + otherLine).utf8).write(to: dir.appendingPathComponent("ledger.jsonl"))
        try Data("{\"completeAt\":\"2026-11-26T07:00:00.000Z\"}\n".utf8).write(to: dir.appendingPathComponent("ledger-state.json"))

        let ledger = try Ledger.open(dataDir: dir)

        XCTAssertEqual(ledger.entries.map(\.ksefNumber), [NUMBER, LATER])
        XCTAssertEqual(ledger.duplicates, 1)
        XCTAssertEqual(
            yearSummary(dataDir: dir, ledgerCompleted: true, now: NOW).text, "2026 netto · wydatki 87,20 PLN · przychody 0,00 PLN"
        )
    }

    func testATornLastLineIsDroppedAndCut() throws {
        let dir = try temporaryDirectory()
        let file = dir.appendingPathComponent("ledger.jsonl")
        try Data((PINNED_LINE + otherLine + "{\"ksefNumber\":").utf8).write(to: file)

        let ledger = try Ledger.open(dataDir: dir)

        XCTAssertEqual(ledger.entries.count, 2)
        XCTAssertTrue(ledger.tornLineDropped)
        XCTAssertEqual(try text(file), PINNED_LINE + otherLine)
        XCTAssertFalse(try Ledger.open(dataDir: dir).tornLineDropped)
    }

    func testABadMiddleLineStillStops() throws {
        let dir = try temporaryDirectory()
        try Data((PINNED_LINE + "{\"ksefNumber\":\n" + otherLine).utf8).write(to: dir.appendingPathComponent("ledger.jsonl"))

        XCTAssertEqual(thrown { try Ledger.open(dataDir: dir) }, "Uszkodzony plik ledger.jsonl, linia 2")
    }

    func testAnAppendStartsOnItsOwnLine() throws {
        let dir = try temporaryDirectory()
        let file = dir.appendingPathComponent("ledger.jsonl")
        try Data(PINNED_LINE.dropLast().utf8).write(to: file)

        let ledger = try Ledger.open(dataDir: dir)
        XCTAssertFalse(ledger.tornLineDropped)
        try ledger.add(try ledgerEntry(metadata(LATER), subject: .buyer))

        XCTAssertEqual(try text(file).split(separator: "\n").count, 2)
        XCTAssertEqual(try Ledger.open(dataDir: dir).entries.map(\.ksefNumber), [NUMBER, LATER])
    }

    func testAnAppendToATerminatedLedgerChangesNothingElse() throws {
        let dir = try temporaryDirectory()
        let file = dir.appendingPathComponent("ledger.jsonl")
        try Data(PINNED_LINE.utf8).write(to: file)

        try Ledger.open(dataDir: dir).add(try ledgerEntry(metadata(LATER), subject: .buyer))

        XCTAssertEqual(try text(file), PINNED_LINE + otherLine)
    }

    func testTheReadOnlyLoaderNeverWrites() throws {
        let dir = try temporaryDirectory()
        let file = dir.appendingPathComponent("ledger.jsonl")
        let torn = Data((PINNED_LINE + otherLine + "{\"ksefNumber\":").utf8)
        try torn.write(to: file)

        let ledger = try Ledger.open(dataDir: dir, truncate: false)

        XCTAssertEqual(ledger.entries.count, 2)
        XCTAssertTrue(ledger.tornLineDropped)
        XCTAssertEqual(try Data(contentsOf: file), torn)
    }

    func testTheV1ShapedReaderStillDecodesV2LedgerLinesAndState() throws {
        struct V1Entry: Decodable, Equatable {
            let ksefNumber: String
            let subjectType: String
            let issueDate: String
            let invoiceType: String
            let currency: String
            let netAmount: Double
            let grossAmount: Double
            let vatAmount: Double
        }
        struct V1State: Decodable, Equatable {
            let Subject2: String?
            let completeAt: String?
        }
        let dir = try temporaryDirectory()
        let ledger = try Ledger.open(dataDir: dir)
        try ledger.add(ledgerEntry(metadata(), subject: .buyer))
        try ledger.add(ledgerEntry(metadata(LATER, buyer: Buyer(identifier: .init(type: "VatUe", value: "DE1"), name: "K")), subject: .seller))
        try ledger.setSince(2025)
        try ledger.writeCheckpoint(.buyer, "a")
        try ledger.writeCompleteAt(instant("2026-11-26T13:00:41.123Z"))

        let lines = try text(dir.appendingPathComponent("ledger.jsonl")).split(separator: "\n")
        let decoded = try lines.map { try JSONDecoder().decode(V1Entry.self, from: Data($0.utf8)) }

        XCTAssertEqual(decoded.map(\.ksefNumber), [NUMBER, LATER])
        XCTAssertEqual(decoded.map(\.netAmount), [43.6, 43.6])
        XCTAssertEqual(decoded.map(\.subjectType), ["Subject2", "Subject1"])
        let state = try JSONDecoder().decode(V1State.self, from: Data(contentsOf: dir.appendingPathComponent("ledger-state.json")))
        XCTAssertEqual(state, V1State(Subject2: "a", completeAt: "2026-11-26T13:00:41.123Z"))
    }

    func testSinceFollowsCompleteAtAndSurvivesRewrites() throws {
        let dir = try temporaryDirectory()
        let ledger = try Ledger.open(dataDir: dir)
        try ledger.setSince(2025)
        XCTAssertEqual(try text(dir.appendingPathComponent("ledger-state.json")), "{\"since\":2025}\n")

        try ledger.skip(.buyer, SKIPPED)
        try ledger.writeCompleteAt(instant("2026-11-26T13:00:41.123Z"))
        try ledger.writeCheckpoint(.buyer, "a")

        XCTAssertEqual(
            try text(dir.appendingPathComponent("ledger-state.json")),
            "{\"Subject2\":\"a\",\"completeAt\":\"2026-11-26T13:00:41.123Z\",\"since\":2025,"
                + "\"skipped\":[{\"subjectType\":\"Subject2\",\"ksefNumber\":\"\(SKIPPED)\"}]}\n"
        )
        XCTAssertEqual(try Ledger.open(dataDir: dir).since, 2025)
    }

    func testStateKeepsItsKeyOrder() throws {
        let dir = try temporaryDirectory()
        let ledger = try Ledger.open(dataDir: dir)
        try ledger.add(ledgerEntry(metadata(), subject: .buyer))

        try ledger.writeCheckpoint(.seller, "b")
        try ledger.writeCheckpoint(.buyer, "a")
        try ledger.writeCompleteAt(instant("2026-11-26T13:00:41.123Z"))

        XCTAssertEqual(
            try text(dir.appendingPathComponent("ledger-state.json")),
            "{\"Subject2\":\"a\",\"Subject1\":\"b\",\"completeAt\":\"2026-11-26T13:00:41.123Z\"}\n"
        )
        let reopened = try Ledger.open(dataDir: dir)
        XCTAssertEqual(reopened.checkpoint(.buyer), "a")
        XCTAssertEqual(reopened.checkpoint(.seller), "b")
        XCTAssertEqual(reopened.completeAt, "2026-11-26T13:00:41.123Z")
        XCTAssertEqual(reopened.entries, ledger.entries)
        XCTAssertTrue(reopened.has(.buyer, NUMBER))
        XCTAssertFalse(reopened.has(.seller, NUMBER))
    }

    func testUnreadableFilesFailLoudly() throws {
        let ledgerFile: (URL) -> URL = { $0.appendingPathComponent("ledger.jsonl") }
        let truncated = try temporaryDirectory()
        try Data((PINNED_LINE + "{\"ksefNumber\":\n").utf8).write(to: ledgerFile(truncated))
        XCTAssertEqual(thrown { try Ledger.open(dataDir: truncated) }, "Uszkodzony plik ledger.jsonl, linia 2")

        let otherSubject = try temporaryDirectory()
        let line = PINNED_LINE.replacingOccurrences(of: "Subject2", with: "Subject3")
        try Data((PINNED_LINE + PINNED_LINE + line).utf8).write(to: ledgerFile(otherSubject))
        XCTAssertEqual(thrown { try Ledger.open(dataDir: otherSubject) }, "Uszkodzony plik ledger.jsonl, linia 3")

        let badState = try temporaryDirectory()
        try Data("[]".utf8).write(to: badState.appendingPathComponent("ledger-state.json"))
        XCTAssertEqual(thrown { try Ledger.open(dataDir: badState) }, "Uszkodzony plik ledger-state.json")

        let empty = try temporaryDirectory()
        let ledger = try Ledger.open(dataDir: empty)
        XCTAssertEqual(ledger.entries, [])
        XCTAssertNil(ledger.checkpoint(.buyer))
        XCTAssertNil(ledger.checkpoint(.seller))
        XCTAssertNil(ledger.completeAt)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: empty.path), [])
    }

    private func thrown(_ body: () throws -> Any) -> String? {
        do {
            _ = try body()
            return nil
        } catch {
            return errorMessage(error)
        }
    }

    func testRejectsMetadataItCannotSum() {
        let invalid = [
            metadata(net: nil), metadata(vat: nil), metadata(type: nil), metadata(gross: 1.005), metadata(issueDate: "2026-1-1"),
        ]
        for invoice in invalid {
            XCTAssertEqual(
                thrown { try ledgerEntry(invoice, subject: .buyer) },
                "Nieprawidłowe metadane faktury \"\(NUMBER)\" do podsumowania roku"
            )
        }
        XCTAssertEqual(
            thrown { try ledgerEntry(metadata("x", net: nil), subject: .buyer) }, "Nieprawidłowe metadane faktury \"x\" do podsumowania roku"
        )
    }

    func testStartsAtWarsawNewYearWithoutACheckpoint() async throws {
        let dir = try temporaryDirectory()
        let ledger = try Ledger.open(dataDir: dir)
        let windows = Locked<[Window]>([])
        let newYearsInvoice = metadata(issueDate: "2026-01-01", storedAt: "2025-12-31T23:30:00.0000000+00:00")

        let outcome = try await sync(.buyer, ledger, queries(windows) { $0.from == "2026-01-01T00:00:00+01:00" ? [newYearsInvoice] : [] })

        XCTAssertEqual(outcome, .complete)
        XCTAssertEqual(windows.value.first?.from, "2026-01-01T00:00:00+01:00")
        XCTAssertEqual(windows.value.count, 4)
        XCTAssertEqual(windows.value.map { $0.to == nil }, [false, false, false, true])
        XCTAssertEqual(try text(dir.appendingPathComponent("ledger.jsonl")).split(separator: "\n").count, 1)
        XCTAssertEqual(ledger.checkpoint(.buyer), HWM)
    }

    func testResumesFromALaterCheckpointAndSkipsAnEarlierOne() async throws {
        let later = try Ledger.open(dataDir: try temporaryDirectory())
        try later.writeCheckpoint(.buyer, "2026-11-20T00:00:00.000Z")
        let laterWindows = Locked<[Window]>([])
        _ = try await sync(.buyer, later, queries(laterWindows))
        XCTAssertEqual(laterWindows.value.first?.from, "2026-11-20T00:00:00.000Z")

        let earlier = try Ledger.open(dataDir: try temporaryDirectory())
        try earlier.writeCheckpoint(.buyer, "2024-06-01T00:00:00.000Z")
        let earlierWindows = Locked<[Window]>([])
        _ = try await sync(.buyer, earlier, queries(earlierWindows))
        XCTAssertEqual(earlierWindows.value.first?.from, "2026-01-01T00:00:00+01:00")
    }

    func testResumesFromAPreviousYearCheckpointAfterNewYear() async throws {
        let dir = try temporaryDirectory()
        let ledger = try Ledger.open(dataDir: dir)
        try ledger.writeCheckpoint(.buyer, "2026-12-31T21:00:00.000Z")
        let windows = Locked<[Window]>([])
        let lateInvoice = metadata(issueDate: "2026-12-31", storedAt: "2026-12-31T22:30:00.0000000+00:00")

        let outcome = try await sync(
            .buyer, ledger, queries(windows) { $0.from == "2026-12-31T21:00:00.000Z" ? [lateInvoice] : [] },
            year: 2027, now: instant("2027-01-01T08:00:00Z")
        )

        XCTAssertEqual(outcome, .complete)
        XCTAssertEqual(windows.value.first?.from, "2026-12-31T21:00:00.000Z")
        XCTAssertEqual(try text(dir.appendingPathComponent("ledger.jsonl")).split(separator: "\n").count, 1)
    }

    func testAnOlderCheckpointStartsAtTheCurrentYear() async throws {
        let ledger = try Ledger.open(dataDir: try temporaryDirectory())
        try ledger.writeCheckpoint(.buyer, "2025-06-01T00:00:00.000Z")
        let windows = Locked<[Window]>([])

        _ = try await sync(.buyer, ledger, queries(windows), year: 2027, now: instant("2027-01-01T08:00:00Z"))

        XCTAssertEqual(windows.value.first?.from, "2027-01-01T00:00:00+01:00")
    }

    func testAnExplicitRebuildYearSetsTheFloor() async throws {
        let fresh = try Ledger.open(dataDir: try temporaryDirectory())
        let freshWindows = Locked<[Window]>([])
        _ = try await sync(.buyer, fresh, queries(freshWindows), year: 2027, floorYear: 2026, now: instant("2027-01-01T08:00:00Z"))
        XCTAssertEqual(freshWindows.value.first?.from, "2026-01-01T00:00:00+01:00")

        let resumed = try Ledger.open(dataDir: try temporaryDirectory())
        try resumed.writeCheckpoint(.buyer, "2025-03-01T00:00:00.000Z")
        let resumedWindows = Locked<[Window]>([])
        _ = try await sync(.buyer, resumed, queries(resumedWindows), year: 2027, floorYear: 2025, now: instant("2027-01-01T08:00:00Z"))
        XCTAssertEqual(resumedWindows.value.first?.from, "2025-03-01T00:00:00.000Z")
    }

    func testAnEarlierSinceDoesNotMoveACheckpointThatIsAlreadyPast() async throws {
        let ledger = try Ledger.open(dataDir: try temporaryDirectory())
        try ledger.writeCheckpoint(.buyer, "2026-11-01T00:00:00.000Z")
        let windows = Locked<[Window]>([])

        _ = try await sync(.buyer, ledger, queries(windows), year: 2026, floorYear: 2023, now: instant("2026-12-15T08:00:00Z"))

        XCTAssertEqual(windows.value.first?.from, "2026-11-01T00:00:00.000Z")
    }

    func testAppendsEachInvoiceOnceAcrossReListedWindows() async throws {
        let dir = try temporaryDirectory()
        let invoice = metadata()
        let listsEverywhere = { @Sendable (_: Window) in [invoice] }

        _ = try await sync(.buyer, try Ledger.open(dataDir: dir), queries(Locked([]), invoices: listsEverywhere))
        XCTAssertEqual(try text(dir.appendingPathComponent("ledger.jsonl")), PINNED_LINE)

        let ledger = try Ledger.open(dataDir: dir)
        try ledger.writeCheckpoint(.buyer, "2026-01-01T00:00:00.000Z")
        _ = try await sync(.buyer, ledger, queries(Locked([]), invoices: listsEverywhere))
        XCTAssertEqual(try text(dir.appendingPathComponent("ledger.jsonl")), PINNED_LINE)
    }

    func testKeepsSubjectsApart() async throws {
        let dir = try temporaryDirectory()
        let ledger = try Ledger.open(dataDir: dir)
        let invoice = metadata()
        let listsEverywhere = { @Sendable (_: Window) in [invoice] }

        _ = try await sync(.buyer, ledger, queries(Locked([]), invoices: listsEverywhere))
        _ = try await sync(.seller, ledger, queries(Locked([]), invoices: listsEverywhere))

        let lines = try text(dir.appendingPathComponent("ledger.jsonl")).split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].contains("\"subjectType\":\"Subject2\""))
        XCTAssertTrue(lines[1].contains("\"subjectType\":\"Subject1\""))
        XCTAssertEqual(
            try text(dir.appendingPathComponent("ledger-state.json")), "{\"Subject2\":\"\(HWM)\",\"Subject1\":\"\(HWM)\"}\n"
        )
    }

    func testARateLimitIsPartialAndKeepsTheCheckpoint() async throws {
        let dir = try temporaryDirectory()
        let ledger = try Ledger.open(dataDir: dir)
        let windows = Locked<[Window]>([])
        let invoice = metadata()

        let outcome = try await sync(.buyer, ledger, queries(windows, rateLimitedAt: 2) { $0.from == "2026-01-01T00:00:00+01:00" ? [invoice] : [] })

        XCTAssertEqual(outcome, .partial("Limit zapytań KSeF — trzeba odczekać 900 s."))
        XCTAssertEqual(ledger.checkpoint(.buyer), windows.value[0].to)
        XCTAssertNotNil(windows.value[0].to)
        XCTAssertEqual(try text(dir.appendingPathComponent("ledger.jsonl")), PINNED_LINE)
    }

    func testNoTwoLedgerQueriesGoOutWithoutAPauseBetweenThem() async throws {
        let events = Locked<[String]>([])
        let query: (Subject) -> Query = { _ in
            { window, _ in
                events.update { $0.append("query") }
                return MetadataPage(hasMore: false, isTruncated: false, permanentStorageHwmDate: window.to ?? HWM, invoices: [])
            }
        }

        let completed = await updateLedger(
            dataDir: try temporaryDirectory(), query: query, tokenValidUntil: KsefTime.iso(NOW.addingTimeInterval(900)), now: { NOW },
            sleep: { milliseconds in events.update { $0.append("sleep \(milliseconds)") } }, log: { _ in }
        )

        XCTAssertTrue(completed)
        XCTAssertEqual(events.value, Array(repeating: ["sleep 500", "query"], count: 8).flatMap { $0 })
    }

    func testTheLedgerStopsQuietlyBeforeTheAccessTokenExpiresAndTheNextRunResumes() async throws {
        let dir = try temporaryDirectory()
        let clock = FakeClock(NOW)
        let windows = Locked<[Window]>([])
        let logs = Locked<[String]>([])
        let problems = Locked<[String]>([])
        let query: (Subject) -> Query = { _ in
            { window, _ in
                let call = windows.update { listed in
                    listed.append(window)
                    return listed.count
                }
                // The third answer arrives so late that the token has less than its margin left.
                if call == 3 { clock.sleep(870_000) }
                return MetadataPage(hasMore: false, isTruncated: false, permanentStorageHwmDate: window.to ?? HWM, invoices: [])
            }
        }
        func update() async -> Bool {
            await updateLedger(
                dataDir: dir, query: query, tokenValidUntil: KsefTime.iso(clock.now.addingTimeInterval(900)), now: { clock.now },
                sleep: { clock.sleep($0) }, log: { line in logs.update { $0.append(line) } },
                onProblem: { reason in problems.update { $0.append(reason) } }
            )
        }

        let first = await update()

        XCTAssertFalse(first)
        XCTAssertEqual(windows.value.count, 3, "no query goes out with a token about to expire")
        XCTAssertEqual(problems.value, [], "an expected stop is no problem")
        XCTAssertTrue(logs.value.contains("ledger stopped: token expires soon"), "\(logs.value)")
        let stopped = try Ledger.open(dataDir: dir)
        XCTAssertEqual(stopped.checkpoint(.buyer), windows.value[2].to)
        XCTAssertNotNil(windows.value[2].to)
        XCTAssertNil(stopped.completeAt)

        let second = await update()

        XCTAssertTrue(second)
        XCTAssertEqual(windows.value.count, 8, "the next run continues from the checkpoint instead of walking the year again")
        XCTAssertEqual(problems.value, [])
        XCTAssertNotNil(try Ledger.open(dataDir: dir).completeAt)
    }

    func testATokenAlreadyWithinItsMarginStillLetsTheRebuildAdvanceInEveryRun() async throws {
        let dir = try temporaryDirectory()
        let windows = Locked<[Window]>([])
        let logs = Locked<[String]>([])
        let problems = Locked<[String]>([])
        let expiringSoon = KsefTime.iso(NOW.addingTimeInterval(30))
        func update() async -> Bool {
            await updateLedger(
                dataDir: dir, query: { _ in queries(windows, invoices: { _ in [] }) }, tokenValidUntil: expiringSoon, now: { NOW },
                sleep: { _ in }, log: { line in logs.update { $0.append(line) } }, onProblem: { reason in problems.update { $0.append(reason) } }
            )
        }

        let first = await update()

        XCTAssertFalse(first)
        XCTAssertEqual(windows.value.count, 1, "the first query goes out, the second does not")
        let sent = try XCTUnwrap(windows.value.first)
        XCTAssertEqual(try Ledger.open(dataDir: dir).checkpoint(.buyer), sent.to)
        XCTAssertNotNil(sent.to)
        XCTAssertEqual(problems.value, [], "an expected stop is no problem")
        XCTAssertEqual(logs.value, ["ledger stopped: token expires soon"])

        var runs = 1
        var completed = false
        while !completed && runs < 12 {
            let before = windows.value.count
            completed = await update()
            runs += 1
            XCTAssertGreaterThan(windows.value.count, before, "run \(runs) sends a query")
            XCTAssertLessThanOrEqual(windows.value.count, before + 2, "run \(runs) sends at most one query per subject")
        }

        XCTAssertTrue(completed, "the rebuild never stalls")
        XCTAssertEqual(runs, 7, "four windows per subject; a finished subject re-polls its open window and the other still advances")
        XCTAssertEqual(problems.value, [])
        XCTAssertNotNil(try Ledger.open(dataDir: dir).completeAt)
    }

    func testInvalidMetadataOfAMalformedNumberStopsBeforeTheCheckpoint() async throws {
        let dir = try temporaryDirectory()
        let ledger = try Ledger.open(dataDir: dir)
        let invoice = metadata("x", net: nil)

        let message = await thrownMessage { try await self.sync(.buyer, ledger, queries(Locked([])) { _ in [invoice] }) }

        XCTAssertEqual(message, "Nieprawidłowe metadane faktury \"x\" do podsumowania roku")
        XCTAssertFalse(exists(dir.appendingPathComponent("ledger.jsonl")))
        XCTAssertFalse(exists(dir.appendingPathComponent("ledger-state.json")))
        XCTAssertNil(ledger.checkpoint(.buyer))
    }

    private var skippedState: String {
        "\"skipped\":[{\"subjectType\":\"Subject2\",\"ksefNumber\":\"\(SKIPPED)\"}]"
    }

    func testAnInvoiceItCannotSumIsSkippedRecordedAndLoggedOnce() async throws {
        let dir = try temporaryDirectory()
        let invoices = [metadata(), metadata(SKIPPED, net: nil), metadata(LATER)]
        let listsEverywhere = { @Sendable (_: Window) in invoices }
        let logs = Locked<[String]>([])
        let log: @Sendable (String) -> Void = { line in logs.update { $0.append(line) } }
        let ledger = try Ledger.open(dataDir: dir)

        let outcome = try await sync(.buyer, ledger, queries(Locked([]), invoices: listsEverywhere), log: log)

        XCTAssertEqual(outcome, .complete)
        XCTAssertEqual(ledger.entries.map(\.ksefNumber), [NUMBER, LATER])
        XCTAssertEqual(ledger.checkpoint(.buyer), HWM)
        XCTAssertEqual(ledger.skipped, [SkippedInvoice(subjectType: .buyer, ksefNumber: SKIPPED)])
        let state = try text(dir.appendingPathComponent("ledger-state.json"))
        XCTAssertEqual(state, "{\"Subject2\":\"\(HWM)\",\(skippedState)}\n")
        let reason = "Nieprawidłowe metadane faktury \"\(SKIPPED)\" do podsumowania roku"
        XCTAssertEqual(logs.value, ["ledger Subject2 skipped \"\(SKIPPED)\": \(reason)"])

        let again = try Ledger.open(dataDir: dir)
        _ = try await sync(.buyer, again, queries(Locked([]), invoices: listsEverywhere), log: log)

        XCTAssertEqual(again.skipped.count, 1)
        XCTAssertEqual(again.entries.count, 2)
        XCTAssertEqual(try text(dir.appendingPathComponent("ledger-state.json")), state)
        XCTAssertEqual(logs.value.count, 1)
    }

    func testASkipIsRecordedEvenWhenNoCheckpointIsWritten() async throws {
        let dir = try temporaryDirectory()
        let invoice = metadata(SKIPPED, net: nil)
        let query: Query = { _, _ in
            MetadataPage(hasMore: false, isTruncated: false, permanentStorageHwmDate: nil, invoices: [invoice])
        }

        let ledger = try Ledger.open(dataDir: dir)
        try ledger.writeCheckpoint(.buyer, "2026-11-20T00:00:00.000Z")

        let outcome = try await sync(.buyer, ledger, query)

        XCTAssertEqual(outcome, .complete)
        XCTAssertEqual(
            try text(dir.appendingPathComponent("ledger-state.json")), "{\"Subject2\":\"2026-11-20T00:00:00.000Z\",\(skippedState)}\n"
        )
    }

    func testTheSameNumberOnTheOtherSubjectIsSkippedSeparately() async throws {
        let ledger = try Ledger.open(dataDir: try temporaryDirectory())
        let invoice = metadata(SKIPPED, net: nil)
        let listsEverywhere = { @Sendable (_: Window) in [invoice] }

        _ = try await sync(.buyer, ledger, queries(Locked([]), invoices: listsEverywhere))
        _ = try await sync(.seller, ledger, queries(Locked([]), invoices: listsEverywhere))

        XCTAssertEqual(ledger.skipped.map(\.subjectType), [.buyer, .seller])
    }

    func testStateWritesSkippedLastAndKeepsItAcrossRewrites() throws {
        let dir = try temporaryDirectory()
        let ledger = try Ledger.open(dataDir: dir)
        try ledger.skip(.buyer, SKIPPED)
        try ledger.skip(.seller, LATER)

        try ledger.writeCheckpoint(.seller, "b")
        try ledger.writeCheckpoint(.buyer, "a")
        try ledger.writeCompleteAt(instant("2026-11-26T13:00:41.123Z"))

        XCTAssertEqual(
            try text(dir.appendingPathComponent("ledger-state.json")),
            "{\"Subject2\":\"a\",\"Subject1\":\"b\",\"completeAt\":\"2026-11-26T13:00:41.123Z\","
                + "\"skipped\":[{\"subjectType\":\"Subject2\",\"ksefNumber\":\"\(SKIPPED)\"},"
                + "{\"subjectType\":\"Subject1\",\"ksefNumber\":\"\(LATER)\"}]}\n"
        )
        let reopened = try Ledger.open(dataDir: dir)
        XCTAssertEqual(reopened.skipped, ledger.skipped)
        XCTAssertTrue(reopened.has(.buyer, SKIPPED))
        XCTAssertFalse(reopened.has(.seller, SKIPPED))
    }
}
