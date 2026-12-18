import XCTest
@testable import KsefCore

// Query budget: one run costs 1 (purchase download) + the 90-day windows of both sides from 1 January of the previous year, and
// that count grows with the date, one more window per side as the year goes on: 1 + 8 + 8 = 17 in mid-December, 19 from
// 22 December. TEST allows 20 per hour, so this is the only E2E to run in that hour.
private let queryLimitPerHour = 20

/// Counts the metadata queries the run sends; everything else passes through.
private struct CountingTransport: HTTPTransport {
    let inner: any HTTPTransport
    let count: Locked<Int>

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if request.url?.path.hasSuffix("/invoices/query/metadata") == true { count.update { $0 += 1 } }
        return try await inner.send(request)
    }
}

/// A version 1 folder for a fresh NIP on KSeF TEST, one run: the ledger is moved aside and rebuilt from the previous year.
final class UpgradeE2ETests: XCTestCase {
    func testAVersionOneFolderIsRebuiltFromThePreviousYearInOneRun() async throws {
        continueAfterFailure = false
        executionTimeAllowance = 10 * 60
        let wait: @Sendable (Int) async -> Void = { try? await Task.sleep(for: .milliseconds($0)) }

        let dir = try temporaryDirectory()
        let nip = randomNip()
        let credentials = try TestCredentials.make(nip: nip, keyType: .ec, in: dir)
        let dataDir = dir.appendingPathComponent("data")
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)

        // As the installed build left it: no formatVersion, a checkpoint, a ledger line without counterparty or hash, and its state.
        let now = Date()
        let year = warsawYear(now)
        let oldLedger = "{\"ksefNumber\":\"\(nip)-\(year)0101-ABCDEF123456-AB\",\"subjectType\":\"Subject2\",\"issueDate\":\"\(year)-01-01\","
            + "\"invoiceType\":\"Vat\",\"currency\":\"PLN\",\"netAmount\":100,\"grossAmount\":123,\"vatAmount\":23}\n"
        let checkpoint = KsefTime.iso(now.addingTimeInterval(-3600))
        let oldState = "{\"Subject2\":\"\(checkpoint)\",\"Subject1\":\"\(checkpoint)\",\"completeAt\":\"\(KsefTime.iso(now.addingTimeInterval(-86_400)))\"}\n"
        try Data("{\"nip\":\"\(nip)\",\"environment\":\"test\"}\n".utf8).write(to: dataDir.appendingPathComponent("identity.json"))
        try Data("{\"checkpoint\":\"\(checkpoint)\"}\n".utf8).write(to: dataDir.appendingPathComponent("state.json"))
        try Data(oldLedger.utf8).write(to: dataDir.appendingPathComponent("ledger.jsonl"))
        try Data(oldState.utf8).write(to: dataDir.appendingPathComponent("ledger-state.json"))

        let notifications = Locked<[(title: String, message: String)]>([])
        let logs = Locked<[String]>([])
        let queries = Locked(0)
        var options = e2eRunOptions(
            nip: nip, credentials: credentials, dataDir: dataDir, startDate: warsawDay(now),
            snapshotURL: dir.appendingPathComponent("widget.json"), sleep: wait, notifications: notifications, logs: logs
        )
        options.transport = CountingTransport(inner: options.transport, count: queries)

        let summary = await KsefCore.run(options)

        trace("rebuild run: status=\(summary.status.rawValue) metadata queries=\(queries.value) reason=\(summary.reason ?? "-")")
        XCTAssertEqual(summary.status, .complete, "\(summary.reason ?? "")\n\(logs.value.joined(separator: "\n"))")
        XCTAssertNil(summary.salesProblem)
        XCTAssertTrue(
            logs.value.contains("ledger moved aside as ledger-v1; rebuilding from \(year - 1)"), logs.value.joined(separator: "\n")
        )
        XCTAssertFalse(logs.value.contains { $0.hasPrefix("ledger") && $0.contains("stopped") }, logs.value.joined(separator: "\n"))

        XCTAssertEqual(try String(contentsOf: dataDir.appendingPathComponent("ledger-v1.jsonl"), encoding: .utf8), oldLedger)
        XCTAssertEqual(try String(contentsOf: dataDir.appendingPathComponent("ledger-state-v1.json"), encoding: .utf8), oldState)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dataDir.appendingPathComponent("ledger-v1-2.jsonl").path))
        let state = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: dataDir.appendingPathComponent("ledger-state.json"))) as? [String: Any])
        XCTAssertEqual(state["since"] as? Int, year - 1)
        XCTAssertNotNil(state["completeAt"], "the rebuild reached the open window for both subjects")
        XCTAssertEqual(try identityFormatVersion(dataDir), 2)
        XCTAssertEqual(try ledgerLines(dataDir).count, 0, "a fresh NIP has no invoices to list")
        let yearLine = try snapshotYearSummary(dir.appendingPathComponent("widget.json"))
        XCTAssertEqual(yearLine.text, "\(year) netto · wydatki 0,00 PLN · przychody 0,00 PLN")
        XCTAssertEqual(yearLine.warning, false)

        XCTAssertLessThanOrEqual(queries.value, queryLimitPerHour, "metadata queries of the one run")
        XCTAssertEqual(notifications.value.count, 0)
    }
}
