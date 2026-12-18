import XCTest
@testable import KsefCore

final class WidgetSnapshotTests: XCTestCase {
    private let now = instant("2026-11-26T13:00:00.000Z")
    private let invoiceHash = "UtQp9Gpc51y+u3xApZjIjgkpZ01js+J8KflSPW8WzIE="

    private func entry(_ n: Int, _ savedAt: String, sellerName: String? = nil, named: Bool = true) -> IndexEntry {
        IndexEntry(
            ksefNumber: "K\(n)", invoiceNumber: "FV/\(n)", issueDate: "2026-11-20", sellerNip: "1111111111",
            sellerName: named ? (sellerName ?? "Sprzedawca \(n)") : nil, grossAmount: 1230, currency: "PLN",
            permanentStorageDate: "2026-11-20T09:00:00.1234567+00:00", invoiceHash: invoiceHash,
            file: "invoices/2026/11/K\(n).xml", savedAt: savedAt
        )
    }

    private func ten() -> [WidgetInvoice] {
        (1...10).map { widgetInvoice(entry($0, "2026-11-26T12:00:00.000Z"), .prod) }
    }

    private func snapshotFile() throws -> URL {
        try temporaryDirectory().appendingPathComponent("a/b/widget.json")
    }

    func testWidgetInvoiceMapsAnIndexEntryForDisplay() {
        XCTAssertEqual(
            widgetInvoice(entry(1, "2026-11-26T13:00:39.000Z"), .prod),
            WidgetInvoice(
                ksefNumber: "K1", seller: "Sprzedawca 1", sellerNip: "1111111111", invoiceNumber: "FV/1", amount: "1230,00 PLN", issueDate: "2026-11-20",
                savedAt: "2026-11-26T13:00:39.000Z",
                viewUrl: "https://qr.ksef.mf.gov.pl/invoice/1111111111/20-11-2026/UtQp9Gpc51y-u3xApZjIjgkpZ01js-J8KflSPW8WzIE"
            )
        )
    }

    func testWidgetInvoiceFallsBackToTheNIP() {
        XCTAssertEqual(widgetInvoice(entry(1, "2026-11-26T13:00:39.000Z", named: false), .prod).seller, "NIP 1111111111")
    }

    func testWidgetInvoiceFallsBackToTheNIPWhenNothingVisibleIsLeftOfTheName() {
        for name in ["\u{200E}", " \u{202E}\u{200B} ", "\n"] {
            XCTAssertEqual(widgetInvoice(entry(1, "2026-11-26T13:00:39.000Z", sellerName: name), .prod).seller, "NIP 1111111111", name)
        }
        XCTAssertEqual(widgetInvoice(entry(1, "2026-11-26T13:00:39.000Z", sellerName: "\u{202E}Acme\n"), .prod).seller, "Acme")
    }

    func testKeepsTheNewest8NewestFirst() {
        let snapshot = buildSnapshot(status: .complete, reason: nil, failureKey: nil, invoices: ten(), now: now)
        XCTAssertEqual(snapshot.invoices.map(\.ksefNumber), ["K10", "K9", "K8", "K7", "K6", "K5", "K4", "K3"])
    }

    func testCountsTodaysSavesOverTheWholeIndex() {
        let snapshot = buildSnapshot(status: .complete, reason: nil, failureKey: nil, invoices: ten(), now: now)
        XCTAssertEqual(snapshot.savedToday, 10)
        XCTAssertEqual(snapshot.invoices.count, 8)
    }

    func testUsesTheWarsawDay() {
        let invoices = [
            widgetInvoice(entry(1, "2026-11-26T22:50:00.000Z"), .prod),
            widgetInvoice(entry(2, "2026-11-26T23:10:00.000Z"), .prod),
        ]
        let snapshot = buildSnapshot(status: .complete, reason: nil, failureKey: nil, invoices: invoices, now: instant("2026-11-26T23:30:00.000Z"))
        XCTAssertEqual(snapshot.today, "2026-11-27")
        XCTAssertEqual(snapshot.savedToday, 1)
    }

    func testCarriesStatusAndReason() {
        let failed = buildSnapshot(status: .failed, reason: "Brak połączenia z KSeF: fetch failed", failureKey: nil, invoices: [], now: now)
        XCTAssertEqual(failed.status, .failed)
        XCTAssertEqual(failed.reason, "Brak połączenia z KSeF: fetch failed")
        XCTAssertEqual(failed.updatedAt, "2026-11-26T13:00:00.000Z")
        XCTAssertNil(buildSnapshot(status: .complete, reason: nil, failureKey: nil, invoices: [], now: now).reason)
    }

    func testWriteSnapshotWritesPrettyJSONAtomically() throws {
        let url = try snapshotFile()
        let snapshot = buildSnapshot(
            status: .partial, reason: "x", failureKey: nil,
            invoices: [widgetInvoice(entry(1, "2026-11-26T12:00:00.000Z"), .prod)], now: now
        )

        try writeSnapshot(snapshot, to: url)

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), """
            {
              "updatedAt": "2026-11-26T13:00:00.000Z",
              "status": "partial",
              "reason": "x",
              "today": "2026-11-26",
              "savedToday": 1,
              "invoices": [
                {
                  "ksefNumber": "K1",
                  "seller": "Sprzedawca 1",
                  "sellerNip": "1111111111",
                  "invoiceNumber": "FV/1",
                  "amount": "1230,00 PLN",
                  "issueDate": "2026-11-20",
                  "savedAt": "2026-11-26T12:00:00.000Z",
                  "viewUrl": "https://qr.ksef.mf.gov.pl/invoice/1111111111/20-11-2026/UtQp9Gpc51y-u3xApZjIjgkpZ01js-J8KflSPW8WzIE"
                }
              ]
            }

            """)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path), ["widget.json"])
    }

    func testBuildSnapshotWritesFailureKeyOnlyWhenGiven() {
        XCTAssertEqual(buildSnapshot(status: .failed, reason: "long text", failureKey: "KSeF 500", invoices: [], now: now).failureKey, "KSeF 500")
        XCTAssertNil(buildSnapshot(status: .partial, reason: "x", failureKey: nil, invoices: [], now: now).failureKey)
    }

    func testReadPreviousFailureReturnsTheFailureKeyAndDayOfAFailedSnapshot() throws {
        let url = try snapshotFile()
        try writeSnapshot(buildSnapshot(status: .failed, reason: "long text", failureKey: "KSeF 500", invoices: [], now: now), to: url)
        let previous = readPreviousFailure(url)
        XCTAssertEqual(previous?.failureKey, "KSeF 500")
        XCTAssertEqual(previous?.today, "2026-11-26")
    }

    func testReadPreviousFailureIsNilUnlessTheFileIsAFailedSnapshot() throws {
        let url = try snapshotFile()
        XCTAssertNil(readPreviousFailure(url))
        try writeSnapshot(buildSnapshot(status: .partial, reason: "x", failureKey: nil, invoices: [], now: now), to: url)
        XCTAssertNil(readPreviousFailure(url))
        let garbage = [
            "{\"status\":\"failed\"", "null", "\"failed\"", "{\"status\":\"failed\",\"today\":\"2026-11-26\"}",
            "{\"status\":\"failed\",\"failureKey\":\"x\"}", "{\"status\":\"failed\",\"reason\":\"x\",\"today\":\"2026-11-26\"}",
        ]
        for text in garbage {
            try Data(text.utf8).write(to: url)
            XCTAssertNil(readPreviousFailure(url), text)
        }
    }

    func testReadPreviousRowsReturnsTheRowsInIndexOrder() throws {
        let url = try snapshotFile()
        let summary = YearSummaryLine(text: "2026 netto", warning: true)
        try writeSnapshot(
            buildSnapshot(status: .complete, reason: nil, failureKey: nil, invoices: ten(), now: now, yearSummary: summary), to: url
        )

        let previous = readPreviousRows(url)

        XCTAssertEqual(previous.invoices, Array(ten().suffix(8)))
        XCTAssertEqual(previous.yearSummary, summary)
        let rebuilt = buildSnapshot(status: .failed, reason: "x", failureKey: "x", invoices: previous.invoices, now: now)
        XCTAssertEqual(rebuilt.invoices, buildSnapshot(status: .complete, reason: nil, failureKey: nil, invoices: ten(), now: now).invoices)
    }

    func testReadPreviousRowsToleratesMissingFieldsAndSkipsBrokenRows() throws {
        let url = try temporaryDirectory().appendingPathComponent("widget.json")
        let good = "{\"ksefNumber\":\"K1\",\"seller\":\"A\",\"amount\":\"1,00 PLN\",\"issueDate\":\"2026-11-20\",\"viewUrl\":\"https://qr.ksef.mf.gov.pl/x\"}"
        try Data("{\"invoices\":[\(good),{\"ksefNumber\":\"K2\"},3,null]}".utf8).write(to: url)

        let previous = readPreviousRows(url)

        XCTAssertEqual(previous.invoices.map(\.ksefNumber), ["K1"])
        XCTAssertNil(previous.invoices[0].sellerNip)
        XCTAssertNil(previous.yearSummary)
    }

    func testReadPreviousRowsIsEmptyForAMissingOrMalformedFile() throws {
        let url = try temporaryDirectory().appendingPathComponent("widget.json")
        XCTAssertTrue(readPreviousRows(url).invoices.isEmpty)
        for text in ["{\"invoices\"", "null", "[]", "{\"invoices\":{},\"yearSummary\":{\"text\":1},\"credentialNotice\":false}"] {
            try Data(text.utf8).write(to: url)
            let previous = readPreviousRows(url)
            XCTAssertTrue(previous.invoices.isEmpty, text)
            XCTAssertNil(previous.yearSummary, text)
        }
    }

    func testWritesTheTypeScriptBytes() throws {
        let golden = try FormatsFixture.load()
        let entries = try golden.indexLines.map { try JSONDecoder().decode(IndexEntry.self, from: Data($0.utf8)) }
        let url = try snapshotFile()

        try writeSnapshot(
            buildSnapshot(
                status: .failed, reason: "Uwierzytelnienie w KSeF nieudane (kod 460: Błąd)", failureKey: "KSeF 500",
                invoices: entries.map { widgetInvoice($0, .prod) }, now: instant(golden.now)
            ),
            to: url
        )

        // Changed by ADR-0017 under ADR-0015 rule 5: every invoice gains its sellerNip and the sellers are display-safe.
        var expected = golden.snapshotJson
        for entry in entries {
            let raw = entry.sellerName ?? "NIP \(entry.sellerNip)"
            expected = expected.replacingOccurrences(
                of: "      \"seller\": \(JSONValue.string(raw).compact()),\n",
                with: "      \"seller\": \(JSONValue.string(displayText(raw, limit: 200)).compact()),\n"
                    + "      \"sellerNip\": \(JSONValue.string(entry.sellerNip).compact()),\n"
            )
        }
        XCTAssertNotEqual(expected, golden.snapshotJson)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), expected)
    }

    func testWritesTheCredentialNoticeAndSellerNipLast() throws {
        let golden = try FormatsFixture.load()
        let acme = try JSONDecoder().decode(IndexEntry.self, from: Data(golden.indexLines[0].utf8))
        let notice = "Certyfikat KSeF wygasa 26.12.2026 19:29 — wybierz nowy w Ustawieniach."
        let url = try snapshotFile()

        try writeSnapshot(
            buildSnapshot(
                status: .complete, reason: nil, failureKey: nil, invoices: [widgetInvoice(acme, .prod)], now: now,
                yearSummary: YearSummaryLine(text: "2026 netto · wydatki 43,60 PLN · przychody 0,00 PLN", warning: false),
                credentialNotice: notice
            ),
            to: url
        )

        let written = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(written.contains("      \"seller\": \"Acme Sp. z o.o.\",\n      \"sellerNip\": \"\(acme.sellerNip)\",\n"))
        XCTAssertTrue(written.hasSuffix("  },\n  \"credentialNotice\": \"\(notice)\"\n}\n"))
    }

    func testWritesCredentialExpiredAfterTheNoticeOnlyWhenExpired() throws {
        let url = try snapshotFile()
        let notice = "Certyfikat KSeF wygasł 26.12.2026 19:29 — wybierz nowy w Ustawieniach."

        try writeSnapshot(
            buildSnapshot(status: .complete, reason: nil, failureKey: nil, invoices: [], now: now, credentialNotice: notice, credentialExpired: true), to: url
        )
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).hasSuffix("  \"credentialNotice\": \"\(notice)\",\n  \"credentialExpired\": true\n}\n"))

        try writeSnapshot(
            buildSnapshot(status: .complete, reason: nil, failureKey: nil, invoices: [], now: now, credentialNotice: notice), to: url
        )
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("credentialExpired"))
    }

    func testTheSnapshotIsPrivate() throws {
        let url = try snapshotFile()

        try writeSnapshot(buildSnapshot(status: .complete, reason: nil, failureKey: nil, invoices: [], now: now), to: url)

        XCTAssertEqual(try permissions(url.deletingLastPathComponent()), 0o700)
        XCTAssertEqual(try permissions(url), 0o600)
    }

    func testAnExistingSnapshotFolderBecomesPrivate() throws {
        let folder = try temporaryDirectory().appendingPathComponent("old")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let url = folder.appendingPathComponent("widget.json")
        try Data("{}".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)

        try writeSnapshot(buildSnapshot(status: .complete, reason: nil, failureKey: nil, invoices: [], now: now), to: url)

        XCTAssertEqual(try permissions(folder), 0o700)
        XCTAssertEqual(try permissions(url), 0o600)
    }

    func testWritesTheYearSummaryAfterTheInvoices() throws {
        let url = try snapshotFile()

        try writeSnapshot(
            buildSnapshot(
                status: .complete, reason: nil, failureKey: nil, invoices: [], now: now,
                yearSummary: YearSummaryLine(text: "2026 netto · wydatki 43,60 PLN · przychody 0,00 PLN", warning: false)
            ),
            to: url
        )

        let written = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(written.hasSuffix(
            """
              "invoices": [],
              "yearSummary": {
                "text": "2026 netto · wydatki 43,60 PLN · przychody 0,00 PLN",
                "warning": false
              }
            }

            """
        ))
    }

    func testTheWidgetCanReadIt() throws {
        let url = try snapshotFile()
        try writeSnapshot(
            buildSnapshot(status: .partial, reason: "x", failureKey: "k", invoices: ten(), now: now), to: url
        )

        let object = try jsonObject(url)

        XCTAssertNoThrow(try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(XCTUnwrap(object["updatedAt"] as? String)))
        XCTAssertTrue(["complete", "partial", "failed"].contains(object["status"] as? String ?? ""))
        XCTAssertNotNil(object["reason"] as? String)
        XCTAssertNotNil(object["today"] as? String)
        XCTAssertEqual(object["savedToday"] as? Int, 10)
        let invoices = try XCTUnwrap(object["invoices"] as? [[String: Any]])
        XCTAssertEqual(invoices.count, 8)
        for invoice in invoices {
            for key in ["ksefNumber", "seller", "amount", "issueDate", "viewUrl"] {
                XCTAssertNotNil(invoice[key] as? String, key)
            }
        }
    }

    func testKeepsTheNewestNNewestFirst() {
        func rows(_ limit: Int) -> WidgetSnapshot {
            buildSnapshot(status: .complete, reason: nil, failureKey: nil, invoices: ten(), now: now, limit: limit)
        }

        XCTAssertEqual(rows(3).invoices.map(\.ksefNumber), ["K10", "K9", "K8"])
        XCTAssertEqual(rows(20).invoices.map(\.ksefNumber), (1...10).reversed().map { "K\($0)" })
        XCTAssertEqual(rows(0).invoices.map(\.ksefNumber), ["K10"])
        XCTAssertEqual(rows(99).invoices.count, 10)
        for limit in [3, 20, 0, 99] { XCTAssertEqual(rows(limit).savedToday, 10, "\(limit)") }
    }

    func testKeepsAtMostAHundredRows() {
        let many = (1...120).map { widgetInvoice(entry($0, "2026-11-26T12:00:00.000Z"), .prod) }
        func rows(_ limit: Int) -> [String] {
            buildSnapshot(status: .complete, reason: nil, failureKey: nil, invoices: many, now: now, limit: limit).invoices.map(\.ksefNumber)
        }

        XCTAssertEqual(rows(100), (21...120).reversed().map { "K\($0)" })
        XCTAssertEqual(rows(101), rows(100))
        XCTAssertEqual(rows(Int.max).count, 100)
        XCTAssertEqual(rows(50).first, "K120")
    }

    private let rewriteSummary = YearSummaryLine(text: "2026 netto · wydatki 43,60 PLN · przychody 0,00 PLN", warning: true)
    private let rewriteNotice = "Certyfikat KSeF wygasł 26.12.2026 19:29 — wybierz nowy w Ustawieniach."

    private func rewriteSnapshot(limit: Int) -> WidgetSnapshot {
        buildSnapshot(
            status: .partial, reason: "x", failureKey: "k", invoices: ten(), now: now, yearSummary: rewriteSummary,
            credentialNotice: rewriteNotice, credentialExpired: true, limit: limit
        )
    }

    private func settings(in dataDir: URL, count: Int?) -> Settings {
        Settings(
            nip: "5265877635", environment: .prod, startDate: "2026-02-01", dataDir: dataDir.path, verified: true, visibleInvoices: count
        )
    }

    private func writeIndex(_ dataDir: URL, _ text: String? = nil) throws {
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let lines = text ?? (1...10).map { entry($0, "2026-11-26T12:00:00.000Z").jsonLine }.joined()
        try Data(lines.utf8).write(to: dataDir.appendingPathComponent("index.jsonl"))
    }

    func testRewritingTheRowsKeepsEveryOtherFieldByteForByte() throws {
        let dataDir = try temporaryDirectory().appendingPathComponent("data")
        try writeIndex(dataDir)
        let url = try snapshotFile()
        try writeSnapshot(rewriteSnapshot(limit: 8), to: url)

        XCTAssertTrue(rewriteSnapshotRows(at: url, settings: settings(in: dataDir, count: 3), log: { _ in }))

        let expected = try snapshotFile().deletingLastPathComponent().appendingPathComponent("expected.json")
        try writeSnapshot(rewriteSnapshot(limit: 3), to: expected)
        XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: expected))
        XCTAssertEqual(try jsonObject(url)["credentialExpired"] as? Bool, true)
    }

    func testRewritingCanFillAHundredRowsFromALongIndex() throws {
        let dataDir = try temporaryDirectory().appendingPathComponent("data")
        try writeIndex(dataDir, (1...120).map { entry($0, "2026-11-26T12:00:00.000Z").jsonLine }.joined())
        let url = try snapshotFile()
        try writeSnapshot(rewriteSnapshot(limit: 8), to: url)

        XCTAssertTrue(rewriteSnapshotRows(at: url, settings: settings(in: dataDir, count: 100), log: { _ in }))

        let invoices = try XCTUnwrap(try jsonObject(url)["invoices"] as? [[String: Any]])
        XCTAssertEqual(invoices.map { $0["ksefNumber"] as? String }, (21...120).reversed().map { "K\($0)" })
    }

    func testRewritingCanGrowTheRowsFromTheIndex() throws {
        let dataDir = try temporaryDirectory().appendingPathComponent("data")
        try writeIndex(dataDir)
        let url = try snapshotFile()
        try writeSnapshot(rewriteSnapshot(limit: 3), to: url)

        XCTAssertTrue(rewriteSnapshotRows(at: url, settings: settings(in: dataDir, count: 10), log: { _ in }))

        let invoices = try XCTUnwrap(try jsonObject(url)["invoices"] as? [[String: Any]])
        XCTAssertEqual(invoices.map { $0["ksefNumber"] as? String }, (1...10).reversed().map { "K\($0)" })
    }

    func testRewritingAnUnsetCountWritesTheDefault() throws {
        let dataDir = try temporaryDirectory().appendingPathComponent("data")
        try writeIndex(dataDir)
        let url = try snapshotFile()
        try writeSnapshot(rewriteSnapshot(limit: 3), to: url)

        XCTAssertTrue(rewriteSnapshotRows(at: url, settings: settings(in: dataDir, count: nil), log: { _ in }))

        XCTAssertEqual((try jsonObject(url)["invoices"] as? [Any])?.count, 8)
    }

    func testRewritingWritesNothingWithoutAReadableSnapshotOrIndex() throws {
        let dataDir = try temporaryDirectory().appendingPathComponent("data")
        try writeIndex(dataDir)
        let url = try snapshotFile()
        let logs = Locked<[String]>([])

        XCTAssertFalse(rewriteSnapshotRows(at: url, settings: settings(in: dataDir, count: 3), log: { _ in }))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        try writeSnapshot(rewriteSnapshot(limit: 8), to: url)
        let good = try String(contentsOf: url, encoding: .utf8)
        let malformed = [
            "{}", good.replacingOccurrences(of: "\"updatedAt\"", with: "\"updatedAT\""),
            good.replacingOccurrences(of: "\"partial\"", with: "\"weird\""),
            good.replacingOccurrences(of: "\"savedToday\": 10", with: "\"savedToday\": \"10\""),
            good.replacingOccurrences(of: "\"invoices\": [", with: "\"invoices\": \"no\", \"x\": ["),
            good.replacingOccurrences(of: "\"2026-11-26T13:00:00.000Z\"", with: "\"yesterday\""),
            good.replacingOccurrences(of: "\"warning\": true", with: "\"warning\": \"yes\""),
            "[1]", "",
        ]
        for text in malformed {
            try Data(text.utf8).write(to: url)
            XCTAssertFalse(rewriteSnapshotRows(at: url, settings: settings(in: dataDir, count: 3), log: { _ in }), text)
            XCTAssertEqual(try Data(contentsOf: url), Data(text.utf8), text)
        }

        try writeSnapshot(rewriteSnapshot(limit: 8), to: url)
        let before = try Data(contentsOf: url)
        let lines = (1...10).map { entry($0, "2026-11-26T12:00:00.000Z").jsonLine }
        try writeIndex(dataDir, (lines[0..<5] + ["{not json}\n"] + lines[5...]).joined())
        XCTAssertFalse(rewriteSnapshotRows(at: url, settings: settings(in: dataDir, count: 3), log: { line in logs.update { $0.append(line) } }))
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertTrue(logs.value.contains { $0.hasPrefix("snapshot rows not rewritten: ") })
    }

    func testAMissingIndexRewritesNothingButAnEmptyOneEmptiesTheRows() throws {
        let dataDir = try temporaryDirectory().appendingPathComponent("data")
        let url = try snapshotFile()
        try writeSnapshot(rewriteSnapshot(limit: 8), to: url)
        let before = try Data(contentsOf: url)
        let logs = Locked<[String]>([])

        XCTAssertFalse(rewriteSnapshotRows(at: url, settings: settings(in: dataDir, count: 3), log: { line in logs.update { $0.append(line) } }))
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertEqual(logs.value, ["snapshot rows not rewritten: the index cannot be read"])

        try writeIndex(dataDir, "")
        XCTAssertTrue(rewriteSnapshotRows(at: url, settings: settings(in: dataDir, count: 3), log: { _ in }))
        XCTAssertEqual((try jsonObject(url)["invoices"] as? [Any])?.count, 0)
    }

    func testRewritingNeverChangesTheIndex() throws {
        let dataDir = try temporaryDirectory().appendingPathComponent("data")
        let lines = (1...10).map { entry($0, "2026-11-26T12:00:00.000Z").jsonLine }
        try writeIndex(dataDir, lines.joined() + #"{"ksefNumber":"torn"#)
        let indexURL = dataDir.appendingPathComponent("index.jsonl")
        let before = try Data(contentsOf: indexURL)
        let url = try snapshotFile()
        try writeSnapshot(rewriteSnapshot(limit: 8), to: url)
        let logs = Locked<[String]>([])

        XCTAssertTrue(rewriteSnapshotRows(at: url, settings: settings(in: dataDir, count: 5), log: { line in logs.update { $0.append(line) } }))

        XCTAssertEqual(try Data(contentsOf: indexURL), before)
        XCTAssertEqual((try jsonObject(url)["invoices"] as? [Any])?.count, 5)
        XCTAssertEqual(logs.value, ["snapshot rows rewritten count=5"])
    }
}
