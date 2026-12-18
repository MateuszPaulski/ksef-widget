import XCTest
@testable import KsefCore

private let START = instant("2026-11-26T07:00:00Z")
private let HWM = "2026-11-26T06:59:00.1234567+00:00"

private struct Rig {
    let options: RunOptions
    let fake: FakeKsef
    let clock: FakeClock
    let dataDir: URL
    let snapshotURL: URL
    let notifications: Locked<[(title: String, message: String)]>
    let announced: Locked<[(title: String, message: String, numbers: [String])]>
    let logs: Locked<[String]>
}

final class RunTests: XCTestCase {
    private var root: URL!
    private var files: TestCredentialFiles!
    override func setUpWithError() throws {
        root = try temporaryDirectory()
        files = try TestCredentials.make(nip: randomNip(), keyType: .rsa, in: root)
    }

    private func rig(
        invoices: [FakeInvoice] = [], salesInvoices: [FakeInvoice] = [], authStatus: FakeAuthStatus? = nil, fetchError: (any Error)? = nil,
        downloadStatus: (@Sendable (String) -> FakeDownloadAnswer?)? = nil, metadataAnswer: (@Sendable (String) -> FakeDownloadAnswer?)? = nil,
        keyPassword: String? = nil, start: Date = START, dryRun: Bool = false, notify: (@Sendable (String, String) async throws -> Void)? = nil,
        announceMarkURL: URL? = nil, stopRequested: @escaping @Sendable () -> Bool = { false }, recordsNumbers: Bool = false
    ) -> Rig {
        let clock = FakeClock(start)
        let id = UUID().uuidString
        let dataDir = root.appendingPathComponent("data-\(id)")
        let snapshotURL = root.appendingPathComponent("widget-\(id).json")
        let fake = FakeKsef(FakeKsefOptions(
            invoices: invoices, hwm: HWM, now: { clock.now }, authStatus: authStatus,
            downloadStatus: downloadStatus, fetchError: fetchError, salesInvoices: salesInvoices, metadataAnswer: metadataAnswer
        ))
        let notifications = Locked<[(title: String, message: String)]>([])
        let announced = Locked<[(title: String, message: String, numbers: [String])]>([])
        let logs = Locked<[String]>([])
        var options = RunOptions(
            settings: Settings(nip: "5265877635", environment: .test, startDate: "2026-11-01", dataDir: dataDir.path, verified: true),
            certificateURL: files.certificateURL, keyURL: files.keyURL, keyPassword: keyPassword ?? files.password,
            transport: fake, sleep: { clock.sleep($0) }, now: { clock.now },
            notify: notify ?? { title, message in notifications.update { $0.append((title, message)) } },
            log: { line in logs.update { $0.append(line) } },
            snapshotURL: snapshotURL, dryRun: dryRun, announceMarkURL: announceMarkURL, stopRequested: stopRequested
        )
        if recordsNumbers {
            options.notifyInvoices = { title, message, numbers in announced.update { $0.append((title, message, numbers)) } }
        }
        return Rig(
            options: options, fake: fake, clock: clock, dataDir: dataDir, snapshotURL: snapshotURL, notifications: notifications,
            announced: announced, logs: logs
        )
    }

    private func certificateNotAfter() throws -> Date {
        try XCTUnwrap(Certificate(pem: try text(files.certificateURL)).notAfter)
    }

    private func reportURL(_ dataDir: URL) -> URL {
        dataDir.appendingPathComponent("reports/\(warsawDay(START)).md")
    }

    private func indexLines(_ dataDir: URL) throws -> [String] {
        try text(dataDir.appendingPathComponent("index.jsonl")).split(separator: "\n").map(String.init)
    }

    private func metadataQueries(_ r: Rig) async -> Int {
        await r.fake.requests.filter { $0.path.hasPrefix("/invoices/query/metadata") }.count
    }

    private func state(_ dataDir: URL) throws -> NSDictionary {
        try jsonObject(dataDir.appendingPathComponent("state.json")) as NSDictionary
    }

    func testSavesNewInvoicesReportsAndNotifiesOnce() async throws {
        let invoices = [fakeInvoice(1), fakeInvoice(2)]
        let r = rig(invoices: invoices)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(summary.saved.count, 2)
        for invoice in invoices {
            let saved = try Data(contentsOf: r.dataDir.appendingPathComponent("invoices/2026/11/\(invoice.metadata.ksefNumber).xml"))
            XCTAssertEqual(saved, invoice.xml)
        }
        XCTAssertEqual(try indexLines(r.dataDir).count, 2)
        XCTAssertEqual(try state(r.dataDir), ["checkpoint": HWM, "indexEntries": try indexLines(r.dataDir).count] as NSDictionary)
        let report = try text(reportURL(r.dataDir))
        XCTAssertTrue(report.contains("FV/1") && report.contains("FV/2"))
        XCTAssertTrue(report.contains("https://qr-test.ksef.mf.gov.pl/invoice/"))
        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(r.notifications.value.first?.title, "KSeF: 2 nowe faktury")
        XCTAssertEqual(r.logs.value.count, 1)
        XCTAssertTrue(r.logs.value[0].contains("complete"))
    }

    func testRunPassesTheAnnouncedNumbers() async {
        let invoices = [fakeInvoice(1), fakeInvoice(2)]
        let r = rig(invoices: invoices, recordsNumbers: true)

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.announced.value.count, 1)
        XCTAssertEqual(r.announced.value[0].title, "KSeF: 2 nowe faktury")
        XCTAssertEqual(r.announced.value[0].numbers, invoices.map(\.metadata.ksefNumber))
        XCTAssertTrue(r.notifications.value.isEmpty)
    }

    func testAPartialRunPassesTheNumbersItSaved() async {
        let invoices = [fakeInvoice(1), fakeInvoice(2)]
        let second = invoices[1].metadata.ksefNumber
        let r = rig(invoices: invoices, downloadStatus: { $0 == second ? FakeDownloadAnswer(status: 429, headers: ["Retry-After": "900"]) : nil }, recordsNumbers: true)

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.announced.value.map(\.title), ["KSeF: pobrano częściowo (1)"])
        XCTAssertEqual(r.announced.value[0].numbers, [invoices[0].metadata.ksefNumber])
    }

    func testAFailureNotificationCarriesNoNumbers() async {
        let r = rig(authStatus: FakeAuthStatus(code: 460, description: "Błąd certyfikatu", details: nil), recordsNumbers: true)

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.announced.value.map(\.title), ["KSeF: błąd pobierania faktur"])
        XCTAssertEqual(r.announced.value[0].numbers, [])
    }

    func testAFailureAfterSavingCarriesNoNumbersEither() async {
        let invoices = [fakeInvoice(1), fakeInvoice(2)]
        let second = invoices[1].metadata.ksefNumber
        let r = rig(invoices: invoices, downloadStatus: { $0 == second ? FakeDownloadAnswer(status: 500) : nil }, recordsNumbers: true)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.saved.count, 1)
        XCTAssertEqual(r.announced.value.map(\.title), ["KSeF: błąd pobierania faktur"])
        XCTAssertEqual(r.announced.value[0].numbers, [])
    }

    func testTheRecoveryNotificationCarriesOnlyNewNumbers() async throws {
        let markURL = root.appendingPathComponent("mark-numbers.json")
        let r = rig(invoices: (1...4).map(fakeInvoice), announceMarkURL: markURL, recordsNumbers: true)
        try seedACrashedRecovery(r, markURL: markURL)

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.announced.value.map(\.title), ["KSeF: uzupełnianie pliku index.jsonl"])
        XCTAssertEqual(r.announced.value[0].numbers, [fakeInvoice(4).metadata.ksefNumber])
    }

    func testNumbersAreCappedAtFifty() async {
        let r = rig(invoices: (1...55).map(fakeInvoice), recordsNumbers: true)

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.announced.value.count, 1)
        XCTAssertEqual(r.announced.value[0].numbers.count, 50)
        XCTAssertEqual(r.announced.value[0].numbers.first, fakeInvoice(1).metadata.ksefNumber)
    }

    func testASecondRunFindsNothingAndStaysQuiet() async throws {
        let r = rig(invoices: [fakeInvoice(1), fakeInvoice(2)])
        _ = await KsefCore.run(r.options)
        let reportBefore = try text(reportURL(r.dataDir))
        let downloadsBefore = await r.fake.ksefRequests.count

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(summary.saved.count, 0)
        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(try text(reportURL(r.dataDir)), reportBefore)
        XCTAssertEqual(try indexLines(r.dataDir).count, 2)
        let downloadsAfter = await r.fake.ksefRequests.count
        XCTAssertEqual(downloadsAfter, downloadsBefore)
    }

    func testALongRateLimitIsPartialAndResumable() async throws {
        let invoices = [fakeInvoice(1), fakeInvoice(2)]
        let limited = Locked(true)
        let second = invoices[1].metadata.ksefNumber
        let r = rig(invoices: invoices, downloadStatus: { number in
            limited.value && number == second ? FakeDownloadAnswer(status: 429, headers: ["Retry-After": "900"]) : nil
        })

        let first = await KsefCore.run(r.options)

        XCTAssertEqual(first.status, .partial)
        XCTAssertEqual(first.saved.count, 1)
        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(r.notifications.value[0].title, "KSeF: pobrano częściowo (1)")
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains("Status: częściowe — Limit zapytań KSeF — trzeba odczekać 900 s."))
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("state.json")))

        limited.value = false
        let again = await KsefCore.run(r.options)

        XCTAssertEqual(again.status, .complete)
        XCTAssertEqual(again.saved.count, 1)
        XCTAssertEqual(try indexLines(r.dataDir).count, 2)
        XCTAssertEqual(try state(r.dataDir), ["checkpoint": HWM, "indexEntries": try indexLines(r.dataDir).count] as NSDictionary)
    }

    func testAnAuthenticationFailureNotifiesWithTheReason() async throws {
        let r = rig(authStatus: FakeAuthStatus(
            code: 460, description: "Uwierzytelnianie zakończone niepowodzeniem z powodu błędu certyfikatu", details: ["Certyfikat odwołany"]
        ))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(r.notifications.value[0].title, "KSeF: błąd pobierania faktur")
        XCTAssertTrue(r.notifications.value[0].message.hasPrefix("Uwierzytelnienie w KSeF nieudane (kod 460"))
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains("BŁĄD — "))
    }

    func testAWrongKeyPasswordFailsBeforeAnyRequest() async {
        let r = rig(keyPassword: "wrong")

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertTrue(summary.reason?.hasPrefix("Nie można odczytać klucza prywatnego") ?? false)
        let requests = await r.fake.requests.count
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(r.notifications.value.count, 1)
    }

    func testACredentialCloseToExpiryPutsTheNoticeInTheSnapshot() async throws {
        let notAfter = try certificateNotAfter()
        let r = rig(start: notAfter.addingTimeInterval(-10 * 86_400))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        let validity = try XCTUnwrap(credentialValidity(certificateURL: files.certificateURL, now: r.clock.now))
        let notice = try XCTUnwrap(try jsonObject(r.snapshotURL)["credentialNotice"] as? String)
        XCTAssertEqual(notice, credentialSnapshotNotice(validity))
        XCTAssertTrue(notice.hasPrefix("Certyfikat KSeF wygasa "))
        XCTAssertEqual(r.notifications.value.count, 0)
    }

    func testAFreshCredentialWritesNoNotice() async throws {
        let r = rig()

        _ = await KsefCore.run(r.options)

        XCTAssertNil(try jsonObject(r.snapshotURL)["credentialNotice"])
        XCTAssertNil(try jsonObject(r.snapshotURL)["credentialExpired"])
    }

    func testAnExpiredCredentialThatKsefStillAcceptsMarksTheSnapshotExpired() async throws {
        let notAfter = try certificateNotAfter()
        let r = rig(start: notAfter.addingTimeInterval(3600))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        let written = try jsonObject(r.snapshotURL)
        XCTAssertTrue(try XCTUnwrap(written["credentialNotice"] as? String).hasPrefix("Certyfikat KSeF wygasł "))
        XCTAssertEqual(written["credentialExpired"] as? Bool, true)
    }

    func testACredentialCloseToExpiryIsNotMarkedExpired() async throws {
        let notAfter = try certificateNotAfter()
        let r = rig(start: notAfter.addingTimeInterval(-10 * 86_400))

        _ = await KsefCore.run(r.options)

        XCTAssertNotNil(try jsonObject(r.snapshotURL)["credentialNotice"])
        XCTAssertNil(try jsonObject(r.snapshotURL)["credentialExpired"])
    }

    func testALoginRejectedAfterExpiryNamesTheExpiredCertificate() async throws {
        let notAfter = try certificateNotAfter()
        let r = rig(authStatus: FakeAuthStatus(code: 460, description: "Nieważny certyfikat."), start: notAfter.addingTimeInterval(3600))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(summary.reason, expiredCredentialReason(notAfter))
        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(r.notifications.value[0].title, "KSeF: błąd pobierania faktur")
        XCTAssertEqual(r.notifications.value[0].message, expiredCredentialReason(notAfter))
        XCTAssertTrue(r.logs.value.contains { $0.hasPrefix("login failed with an expired certificate: Uwierzytelnienie w KSeF nieudane (kod 460") })
        XCTAssertTrue(try XCTUnwrap(try jsonObject(r.snapshotURL)["credentialNotice"] as? String).hasPrefix("Certyfikat KSeF wygasł "))
    }

    func testAnExpiredCertificateKsefStillAcceptsKeepsFetching() async throws {
        let notAfter = try certificateNotAfter()
        let r = rig(invoices: [fakeInvoice(1)], start: notAfter.addingTimeInterval(3600))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(summary.saved.count, 1)
    }

    func testADryRunNamesAnExpiredCertificate() async throws {
        let notAfter = try certificateNotAfter()
        let r = rig(authStatus: FakeAuthStatus(code: 460, description: "Nieważny certyfikat."), start: notAfter.addingTimeInterval(3600), dryRun: true)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(connectionCheckResult(summary).text, "Błąd: " + expiredCredentialReason(notAfter))
    }

    func testAnOfflineMacFailsAfterRetries() async {
        let r = rig(fetchError: URLError(.notConnectedToInternet))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertTrue(summary.reason?.hasPrefix("Brak połączenia z KSeF: ") ?? false)
        XCTAssertEqual(r.clock.sleeps, [30_000, 30_000, 30_000])
        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(r.notifications.value[0].message, summary.reason)
    }

    func testAFailureAfterSomeInvoicesWereSavedMentionsThem() async throws {
        let invoices = [fakeInvoice(1), fakeInvoice(2)]
        let second = invoices[1].metadata.ksefNumber
        let r = rig(invoices: invoices, downloadStatus: { $0 == second ? FakeDownloadAnswer(status: 500) : nil })

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(summary.saved.count, 1)
        XCTAssertTrue(r.notifications.value[0].message.hasSuffix(" Zapisano wcześniej: 1."))
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains("FV/1"))
    }

    func testADryRunWritesAndNotifiesNothing() async {
        let r = rig(invoices: [fakeInvoice(1), fakeInvoice(2)], dryRun: true)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(summary.saved.count, 0)
        XCTAssertFalse(exists(r.dataDir))
        XCTAssertFalse(exists(r.snapshotURL))
        XCTAssertEqual(r.notifications.value.count, 0)
        let downloads = await r.fake.ksefRequests
        XCTAssertEqual(downloads, [])
        XCTAssertEqual(r.logs.value.count, 1)
        XCTAssertTrue(r.logs.value[0].hasPrefix("dry run: 2 invoices"))
    }

    func testADryRunReportsTheCounts() async {
        let r = rig(invoices: [fakeInvoice(1), fakeInvoice(2)], dryRun: true)
        let summary = await KsefCore.run(r.options)
        XCTAssertEqual(summary.checked, DryRunCounts(listed: 2, notSaved: 2))
    }

    func testAFailedDryRunStaysQuiet() async {
        let r = rig(authStatus: FakeAuthStatus(code: 460, description: "Błąd certyfikatu"), dryRun: true)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertTrue(summary.reason?.hasPrefix("Uwierzytelnienie w KSeF nieudane (kod 460") ?? false)
        XCTAssertFalse(exists(r.dataDir))
        XCTAssertFalse(exists(r.snapshotURL))
        XCTAssertEqual(r.notifications.value.count, 0)
        XCTAssertEqual(r.logs.value.count, 0)
    }

    func testWritesTheWidgetSnapshotAfterSavingInvoices() async throws {
        let r = rig(invoices: [fakeInvoice(1), fakeInvoice(2)])

        _ = await KsefCore.run(r.options)

        let written = try jsonObject(r.snapshotURL)
        XCTAssertEqual(written["status"] as? String, "complete")
        XCTAssertNil(written["reason"])
        XCTAssertEqual(written["today"] as? String, warsawDay(START))
        XCTAssertEqual(written["savedToday"] as? Int, 2)
        let invoices = try XCTUnwrap(written["invoices"] as? [[String: Any]])
        XCTAssertEqual(invoices.map { $0["invoiceNumber"] as? String }, ["FV/2", "FV/1"])
        XCTAssertEqual(invoices[0]["seller"] as? String, "Sprzedawca 2")
        XCTAssertEqual(invoices[0]["amount"] as? String, "200,50 PLN")
        XCTAssertTrue((invoices[0]["viewUrl"] as? String ?? "").hasPrefix("https://qr-test.ksef.mf.gov.pl/invoice/1111111111/20-11-2026/"))
    }

    func testTheSnapshotCarriesTheChosenNumberOfInvoices() async throws {
        let r = rig(invoices: [fakeInvoice(1), fakeInvoice(2), fakeInvoice(3)])
        var options = r.options
        options.settings.visibleInvoices = 2

        _ = await KsefCore.run(options)

        let written = try jsonObject(r.snapshotURL)
        let invoices = try XCTUnwrap(written["invoices"] as? [[String: Any]])
        XCTAssertEqual(invoices.map { $0["invoiceNumber"] as? String }, ["FV/3", "FV/2"])
        XCTAssertEqual(written["savedToday"] as? Int, 3)
    }

    func testAQuietRunStillWritesTheSnapshot() async throws {
        let r = rig(invoices: [fakeInvoice(1), fakeInvoice(2)])
        _ = await KsefCore.run(r.options)
        try FileManager.default.removeItem(at: r.snapshotURL)

        _ = await KsefCore.run(r.options)

        let written = try jsonObject(r.snapshotURL)
        XCTAssertEqual(written["status"] as? String, "complete")
        XCTAssertEqual((written["invoices"] as? [Any])?.count, 2)
    }

    func testAFailedRunRecordsTheFailureInTheSnapshot() async throws {
        let r = rig(authStatus: FakeAuthStatus(code: 460, description: "Błąd certyfikatu"))

        _ = await KsefCore.run(r.options)

        let written = try jsonObject(r.snapshotURL)
        XCTAssertEqual(written["status"] as? String, "failed")
        XCTAssertTrue((written["reason"] as? String ?? "").hasPrefix("Uwierzytelnienie w KSeF nieudane (kod 460"))
        XCTAssertEqual((written["invoices"] as? [Any])?.count, 0)
        XCTAssertEqual(written["savedToday"] as? Int, 0)
    }

    func testACorruptIndexStillGivesAFailedSnapshot() async throws {
        let r = rig()
        try FileManager.default.createDirectory(at: r.dataDir, withIntermediateDirectories: true)
        try Data("{\"ksefNumber\":\n".utf8).write(to: r.dataDir.appendingPathComponent("index.jsonl"))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(summary.reason, "Uszkodzony plik index.jsonl, linia 1")
        let written = try jsonObject(r.snapshotURL)
        XCTAssertEqual(written["status"] as? String, "failed")
        XCTAssertEqual(written["reason"] as? String, "Uszkodzony plik index.jsonl, linia 1")
        XCTAssertEqual((written["invoices"] as? [Any])?.count, 0)
        XCTAssertTrue(r.logs.value.contains { $0.contains("could not read the index for the widget") })
    }

    private func reportSections(_ dataDir: URL) throws -> Int {
        try text(reportURL(dataDir)).split(separator: "\n").filter { $0.hasPrefix("## Uruchomienie") }.count
    }

    func testTheSameFailureTwiceOnOneDayNotifiesOnceAndReportsTwice() async throws {
        let r = rig(fetchError: URLError(.notConnectedToInternet))

        _ = await KsefCore.run(r.options)
        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(try reportSections(r.dataDir), 2)
        XCTAssertEqual(try jsonObject(r.snapshotURL)["status"] as? String, "failed")
        XCTAssertEqual(r.logs.value.filter { $0.contains("repeated failure, notification skipped") }.count, 1)
    }

    func testTheSameFailureOnTheNextWarsawDayNotifiesAgain() async {
        let r = rig(fetchError: URLError(.notConnectedToInternet))

        _ = await KsefCore.run(r.options)
        // 00:30 in Warsaw but still 2026-11-26 in UTC: the comparison must use the Warsaw day.
        var later = r.options
        later.now = { instant("2026-11-26T23:30:00Z") }
        _ = await KsefCore.run(later)

        XCTAssertEqual(r.notifications.value.count, 2)
    }

    private func failing(_ status: Int, _ body: String) -> Rig {
        rig(invoices: [fakeInvoice(1)], downloadStatus: { _ in FakeDownloadAnswer(status: status, body: body) })
    }

    private func sharing(_ snapshotURL: URL, _ r: Rig) -> RunOptions {
        var options = r.options
        options.snapshotURL = snapshotURL
        return options
    }

    func testTwo500ResponsesThatDifferOnlyInATimestampAndReferenceNotifyOnce() async throws {
        let first = failing(500, "{\"timestamp\":\"2026-11-26T07:00:01Z\",\"referenceNumber\":\"20261126-EE-AAAAAAAAAA-0000000001-01\"}")
        let second = failing(500, "{\"timestamp\":\"2026-11-26T08:00:03Z\",\"referenceNumber\":\"20261126-EE-BBBBBBBBBB-0000000002-02\"}")

        _ = await KsefCore.run(first.options)
        _ = await KsefCore.run(sharing(first.snapshotURL, second))

        XCTAssertEqual(first.notifications.value.count, 1)
        XCTAssertEqual(second.notifications.value.count, 0)
        let written = try jsonObject(first.snapshotURL)
        XCTAssertEqual(written["failureKey"] as? String, "KSeF 500")
        XCTAssertTrue((written["reason"] as? String ?? "").contains("BBBBBBBBBB"))
    }

    func testA500FollowedByA401NotifiesBothTimes() async throws {
        let first = failing(500, "x")
        let second = failing(401, "x")

        _ = await KsefCore.run(first.options)
        _ = await KsefCore.run(sharing(first.snapshotURL, second))

        XCTAssertEqual(first.notifications.value.count, 1)
        XCTAssertEqual(second.notifications.value.count, 1)
        XCTAssertEqual(try jsonObject(first.snapshotURL)["failureKey"] as? String, "KSeF 401")
    }

    func testAPreviousFailedSnapshotWithoutFailureKeyNotifies() async throws {
        let r = rig(fetchError: URLError(.notConnectedToInternet))
        let previous = "{\"status\":\"failed\",\"reason\":\"Brak połączenia z KSeF: fetch failed\",\"today\":\"\(warsawDay(START))\"}"
        try Data(previous.utf8).write(to: r.snapshotURL)

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.notifications.value.count, 1)
    }

    func testADifferentReasonNotifies() async {
        let first = rig(fetchError: URLError(.notConnectedToInternet))
        let second = rig(fetchError: URLError(.timedOut))

        _ = await KsefCore.run(first.options)
        _ = await KsefCore.run(sharing(first.snapshotURL, second))

        XCTAssertEqual(first.notifications.value.count, 1)
        XCTAssertEqual(second.notifications.value.count, 1)
    }

    func testAFailureAfterACompleteRunNotifiesAgain() async {
        let first = rig(fetchError: URLError(.notConnectedToInternet))
        let complete = rig()
        let third = rig(fetchError: URLError(.notConnectedToInternet))

        _ = await KsefCore.run(first.options)
        _ = await KsefCore.run(sharing(first.snapshotURL, complete))
        _ = await KsefCore.run(sharing(first.snapshotURL, third))

        XCTAssertEqual(first.notifications.value.count, 1)
        XCTAssertEqual(third.notifications.value.count, 1)
    }

    func testAGarbledPreviousSnapshotNotifies() async throws {
        let r = rig(fetchError: URLError(.notConnectedToInternet))
        try Data("{\"status\":\"failed\"".utf8).write(to: r.snapshotURL)

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(try jsonObject(r.snapshotURL)["status"] as? String, "failed")
    }

    func testARepeatedFailureThatSavedNewInvoicesStillNotifies() async {
        let invoices = [fakeInvoice(1), fakeInvoice(2)]
        let second = invoices[1].metadata.ksefNumber
        func partlyFailing() -> Rig {
            rig(invoices: invoices, downloadStatus: { $0 == second ? FakeDownloadAnswer(status: 500) : nil })
        }
        let first = partlyFailing()
        let again = partlyFailing()

        _ = await KsefCore.run(first.options)
        _ = await KsefCore.run(sharing(first.snapshotURL, again))

        XCTAssertEqual(first.notifications.value.count, 1)
        XCTAssertEqual(again.notifications.value.count, 1)
        XCTAssertTrue(again.notifications.value[0].message.hasSuffix(" Zapisano wcześniej: 1."))
    }

    func testSurvivesAFailingNotifier() async {
        let r = rig(invoices: [fakeInvoice(1)], notify: { _, _ in throw KsefError("Powiadomienia są wyłączone") })

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertTrue(r.logs.value.contains { $0.contains("Powiadomienia są wyłączone") })
    }

    private func writeIdentity(_ dataDir: URL, nip: String, environment: String) throws {
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        try Data("{\"nip\":\"\(nip)\",\"environment\":\"\(environment)\"}\n".utf8).write(to: dataDir.appendingPathComponent("identity.json"))
    }

    private let versionTwoIdentity = "{\"nip\":\"5265877635\",\"environment\":\"test\",\"formatVersion\":2}\n"

    private func mismatchMessage(nip: String, environment: String) -> String {
        "Folder faktur zawiera dane innego podatnika lub środowiska (NIP \(nip), \(environment)). Wybierz inny folder w Ustawieniach."
    }

    func testAFolderOfAnotherNipIsRefusedBeforeAnyRequest() async throws {
        let r = rig(invoices: [fakeInvoice(1)])
        try writeIdentity(r.dataDir, nip: "1111111111", environment: "test")

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(summary.reason, mismatchMessage(nip: "1111111111", environment: "test"))
        let requests = await r.fake.requests.count
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains("BŁĄD — Folder faktur zawiera dane innego podatnika"))
        XCTAssertEqual(try jsonObject(r.snapshotURL)["status"] as? String, "failed")
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("index.jsonl")))
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("state.json")))
    }

    func testAFolderOfAnotherEnvironmentIsRefused() async throws {
        let r = rig(invoices: [fakeInvoice(1)])
        try writeIdentity(r.dataDir, nip: "5265877635", environment: "prod")

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(summary.reason, mismatchMessage(nip: "5265877635", environment: "prod"))
        XCTAssertEqual(summary.saved.count, 0)
    }

    func testAFolderWithoutAMarkerIsAdoptedAndKeepsItsCheckpoint() async throws {
        let r = rig(invoices: [fakeInvoice(1)])
        try FileManager.default.createDirectory(at: r.dataDir, withIntermediateDirectories: true)
        let written = "{\"checkpoint\":\"2026-11-26T05:00:00.0000000+00:00\"}\n"
        try Data(written.utf8).write(to: r.dataDir.appendingPathComponent("state.json"))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("identity.json")), versionTwoIdentity)
        XCTAssertEqual(try state(r.dataDir), ["checkpoint": HWM, "indexEntries": try indexLines(r.dataDir).count] as NSDictionary)
    }

    private func seedShrunkIndex(_ r: Rig) throws -> String {
        let store = try Store.open(dataDir: r.dataDir, now: { START })
        let first = fakeInvoice(1)
        try store.saveInvoice(first.metadata, xml: first.xml)
        let written = "{\"checkpoint\":\"2026-11-20T09:03:00.1234567+00:00\",\"indexEntries\":3}\n"
        try Data(written.utf8).write(to: r.dataDir.appendingPathComponent("state.json"))
        return written
    }

    private let shrinkNote = "Plik index.jsonl ma mniej faktur (1) niż przy ostatnim zapisie stanu (3) — pobieranie wznowiono od 20.11.2026 10:01. Faktury usunięte ze środka pliku nie zostaną pobrane ponownie — pełne ponowne pobranie: usuń razem pliki state.json i index.jsonl."

    func testAShrunkIndexIsRedownloadedAndAnnouncedAsOneSummaryLine() async throws {
        let r = rig(invoices: [fakeInvoice(1), fakeInvoice(2), fakeInvoice(3)], announceMarkURL: root.appendingPathComponent("mark-shrink.json"))
        _ = await KsefCore.run(r.options)
        XCTAssertEqual(r.notifications.value.map(\.title), ["KSeF: 3 nowe faktury"])
        let indexURL = r.dataDir.appendingPathComponent("index.jsonl")
        try Data((try indexLines(r.dataDir)[0] + "\n").utf8).write(to: indexURL)

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.notifications.value.count, 2)
        XCTAssertEqual(r.notifications.value[1].title, "KSeF: uzupełnianie pliku index.jsonl")
        XCTAssertEqual(
            r.notifications.value[1].message, "W pliku index.jsonl brakowało faktur: 2 z 3. Ponownie pobrane: 2. Szczegóły w raporcie."
        )
        XCTAssertEqual(try indexLines(r.dataDir).count, 3)
        XCTAssertEqual(readAnnounceMark(root.appendingPathComponent("mark-shrink.json"))?.indexLines, 3)
        let report = try text(reportURL(r.dataDir))
        XCTAssertTrue(report.contains(shrinkNote))
        XCTAssertTrue(report.contains("Ponownie pobrane faktury, których brakowało w pliku index.jsonl: 2. Nie są to nowe faktury."))
        XCTAssertEqual(report.components(separatedBy: "FV/2").count - 1, 1)
        XCTAssertEqual(try state(r.dataDir), ["checkpoint": HWM, "indexEntries": 3] as NSDictionary)
        XCTAssertTrue(r.logs.value.contains { $0.contains("recovered=2") })
    }

    func testANewInvoiceDuringRecoveryIsCountedAsNew() async throws {
        let r = rig(invoices: (1...4).map(fakeInvoice))
        _ = try seedShrunkIndex(r)

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(r.notifications.value[0].title, "KSeF: uzupełnianie pliku index.jsonl")
        XCTAssertEqual(
            r.notifications.value[0].message,
            "W pliku index.jsonl brakowało faktur: 2 z 3. Ponownie pobrane: 2. Nowe faktury: 1. Szczegóły w raporcie."
        )
        let report = try text(reportURL(r.dataDir))
        XCTAssertTrue(report.contains("FV/4"))
        XCTAssertFalse(report.contains("FV/2") || report.contains("FV/3"))
    }

    private func seedACrashedRecovery(_ r: Rig, markURL: URL) throws {
        let store = try Store.open(dataDir: r.dataDir, now: { START })
        for n in 1...3 {
            let invoice = fakeInvoice(n)
            try store.saveInvoice(invoice.metadata, xml: invoice.xml)
        }
        try writeAnnounceMark(AnnounceMark(dataDir: r.dataDir.path, indexLines: 1), to: markURL)
        let written = "{\"checkpoint\":\"2026-11-20T09:01:00.1234567+00:00\",\"indexEntries\":1,\"recoverUntil\":\"2026-11-20T09:03:00.1234567+00:00\"}\n"
        try Data(written.utf8).write(to: r.dataDir.appendingPathComponent("state.json"))
    }

    func testANewInvoiceAfterACrashedRecoveryIsStillAnnouncedOnce() async throws {
        let markURL = root.appendingPathComponent("mark-crash.json")
        let r = rig(invoices: (1...4).map(fakeInvoice), announceMarkURL: markURL)
        try seedACrashedRecovery(r, markURL: markURL)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(r.notifications.value[0].title, "KSeF: uzupełnianie pliku index.jsonl")
        XCTAssertEqual(r.notifications.value[0].message, "Ponownie pobrane: 2. Nowe faktury: 1. Szczegóły w raporcie.")
        XCTAssertEqual(summary.saved.map(\.invoiceNumber), ["FV/4"])
        let report = try text(reportURL(r.dataDir))
        XCTAssertTrue(report.contains("Ponownie pobrane faktury, których brakowało w pliku index.jsonl: 2. Nie są to nowe faktury."))
        XCTAssertTrue(report.contains("Nowe faktury: 1"))
        XCTAssertTrue(report.contains("FV/4"))
        XCTAssertFalse(report.contains("FV/2") || report.contains("FV/3"))
        XCTAssertEqual(readAnnounceMark(markURL)?.indexLines, 4)
    }

    func testACrashDuringRecoveryDoesNotListOldInvoicesAsNewNextTime() async throws {
        let markURL = root.appendingPathComponent("mark-crash-only.json")
        let r = rig(invoices: (1...3).map(fakeInvoice), announceMarkURL: markURL)
        try seedACrashedRecovery(r, markURL: markURL)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(r.notifications.value.map(\.title), ["KSeF: uzupełnianie pliku index.jsonl"])
        let message = r.notifications.value[0].message
        XCTAssertEqual(message, "Ponownie pobrane: 2. Szczegóły w raporcie.")
        XCTAssertFalse(message.contains("Sprzedawca") || message.contains("200") || message.contains("300"))
        XCTAssertEqual(summary.saved.count, 0)
        let report = try text(reportURL(r.dataDir))
        XCTAssertTrue(report.contains("Ponownie pobrane faktury, których brakowało w pliku index.jsonl: 2. Nie są to nowe faktury."))
        XCTAssertTrue(report.contains("Nowe faktury: 0"))
        XCTAssertFalse(report.contains("FV/"))
    }

    func testUnannouncedNewInvoicesSurviveAShrinkDetectedInTheSameRun() async throws {
        let markURL = root.appendingPathComponent("mark-shrink-unannounced.json")
        let r = rig(invoices: (1...5).map(fakeInvoice), announceMarkURL: markURL)
        let store = try Store.open(dataDir: r.dataDir, now: { START })
        for n in 1...5 {
            let invoice = fakeInvoice(n)
            try store.saveInvoice(invoice.metadata, xml: invoice.xml)
        }
        try writeAnnounceMark(AnnounceMark(dataDir: r.dataDir.path, indexLines: 2), to: markURL)
        // KSeF's high-water mark lies after the newest invoice's storage date.
        let written = "{\"checkpoint\":\"2026-11-20T09:06:00.1234567+00:00\",\"indexEntries\":5}\n"
        try Data(written.utf8).write(to: r.dataDir.appendingPathComponent("state.json"))
        let kept = try indexLines(r.dataDir).enumerated().filter { $0.offset != 1 }.map(\.element)
        try Data((kept.joined(separator: "\n") + "\n").utf8).write(to: r.dataDir.appendingPathComponent("index.jsonl"))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(r.notifications.value.map(\.title), ["KSeF: uzupełnianie pliku index.jsonl"])
        XCTAssertTrue(r.notifications.value[0].message.contains("Ponownie pobrane: 1. Nowe faktury: 2."), r.notifications.value[0].message)
        XCTAssertTrue(Set(["FV/4", "FV/5"]).isSubset(of: Set(summary.saved.map(\.invoiceNumber))))
        XCTAssertFalse(summary.saved.map(\.invoiceNumber).contains("FV/2"))
        XCTAssertTrue(r.logs.value.contains { $0.contains("recovered=1") })
    }

    func testAFailedRunAfterTheRewindRecoversNextTime() async throws {
        let failing = Locked(true)
        let r = rig(
            invoices: (1...3).map(fakeInvoice),
            metadataAnswer: { _ in failing.value ? FakeDownloadAnswer(status: 500) : nil }
        )
        _ = try seedShrunkIndex(r)

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.notifications.value.map(\.title), ["KSeF: błąd pobierania faktur"])
        XCTAssertEqual(
            try text(r.dataDir.appendingPathComponent("state.json")),
            "{\"checkpoint\":\"2026-11-20T09:01:00.1234567+00:00\",\"indexEntries\":1,\"recoverUntil\":\"2026-11-20T09:03:00.1234567+00:00\"}\n"
        )
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains(shrinkNote))

        failing.value = false
        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.notifications.value.count, 2)
        XCTAssertEqual(r.notifications.value[1].title, "KSeF: uzupełnianie pliku index.jsonl")
        XCTAssertEqual(r.notifications.value[1].message, "Ponownie pobrane: 2. Szczegóły w raporcie.")
        XCTAssertEqual(try state(r.dataDir), ["checkpoint": HWM, "indexEntries": 3] as NSDictionary)
    }

    func testAQuitInTheRunThatDetectedTheShrinkStillNotifies() async throws {
        let r = rig(invoices: (1...3).map(fakeInvoice), stopRequested: { true })
        _ = try seedShrunkIndex(r)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.reason, quitStopReason)
        XCTAssertEqual(r.notifications.value.map(\.title), ["KSeF: uzupełnianie pliku index.jsonl"])
        let notification = try XCTUnwrap(r.notifications.value.first)
        XCTAssertTrue(notification.message.contains("W pliku index.jsonl brakowało faktur:"))
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains(shrinkNote))
    }

    func testAFutureRecoverUntilDoesNotHideANewInvoice() async throws {
        let r = rig(invoices: (1...4).map(fakeInvoice))
        let store = try Store.open(dataDir: r.dataDir, now: { START })
        for n in 1...3 {
            let invoice = fakeInvoice(n)
            try store.saveInvoice(invoice.metadata, xml: invoice.xml)
        }
        let written = "{\"checkpoint\":\"2026-11-20T09:03:00.1234567+00:00\",\"indexEntries\":3,\"recoverUntil\":\"2027-06-01T00:00:00Z\"}\n"
        try Data(written.utf8).write(to: r.dataDir.appendingPathComponent("state.json"))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.saved.map(\.invoiceNumber), ["FV/4"])
        XCTAssertEqual(r.notifications.value.map(\.title), ["KSeF: 1 nowa faktura"])
        XCTAssertFalse(r.logs.value.contains { $0.contains("recovered=") })
        XCTAssertEqual(try state(r.dataDir), ["checkpoint": HWM, "indexEntries": 4] as NSDictionary)
    }

    func testADryRunNeverRewinds() async throws {
        let r = rig(invoices: (1...4).map(fakeInvoice), dryRun: true)
        let written = try seedShrunkIndex(r)

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("state.json")), written)
        XCTAssertEqual(r.notifications.value.count, 0)
    }

    func testAMatchingMarkerRunsNormally() async throws {
        let r = rig(invoices: [fakeInvoice(1)])
        try writeIdentity(r.dataDir, nip: "5265877635", environment: "test")

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(summary.saved.count, 1)
    }

    func testADryRunOnAnotherIdentityFailsAndWritesNothing() async throws {
        let r = rig(invoices: [fakeInvoice(1)], dryRun: true)
        try writeIdentity(r.dataDir, nip: "5265877635", environment: "prod")

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(summary.reason, mismatchMessage(nip: "5265877635", environment: "prod"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: r.dataDir.path), ["identity.json"])
        XCTAssertFalse(exists(r.snapshotURL))
        XCTAssertEqual(r.notifications.value.count, 0)
    }

    func testAdoptingAFolderWritesTheMarkerAndRefusesAnotherIdentity() throws {
        let dataDir = root.appendingPathComponent("adopted")
        let settings = Settings(nip: "5265877635", environment: .test, startDate: "2026-11-01", dataDir: dataDir.path, verified: true)

        try adoptDataFolder(settings)
        try adoptDataFolder(settings)

        XCTAssertEqual(try text(dataDir.appendingPathComponent("identity.json")), versionTwoIdentity)
        var other = settings
        other.environment = .prod
        XCTAssertThrowsError(try adoptDataFolder(other)) {
            XCTAssertEqual(errorMessage($0), mismatchMessage(nip: "5265877635", environment: "test"))
        }
    }

    private func ledgerLines(_ dataDir: URL) throws -> [String] {
        try text(dataDir.appendingPathComponent("ledger.jsonl")).split(separator: "\n").map(String.init)
    }

    private func yearSummary(_ snapshotURL: URL) throws -> NSDictionary? {
        try jsonObject(snapshotURL)["yearSummary"] as? NSDictionary
    }

    func testTheLedgerFollowsACompleteDownloadForBothSubjects() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)])

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        let purchase = fakeInvoice(1).metadata
        let sale = fakeInvoice(7).metadata
        XCTAssertEqual(try ledgerLines(r.dataDir), [
            "{\"ksefNumber\":\"5265877635-20261120-000001123456-AB\",\"subjectType\":\"Subject2\",\"issueDate\":\"2026-11-20\","
                + "\"invoiceType\":\"Vat\",\"currency\":\"PLN\",\"netAmount\":100,\"grossAmount\":100.5,\"vatAmount\":0.5,"
                + "\"permanentStorageDate\":\"2026-11-20T09:01:00.1234567+00:00\",\"invoiceNumber\":\"FV/1\","
                + "\"invoiceHash\":\"\(purchase.invoiceHash)\",\"counterpartyType\":\"Nip\",\"counterpartyId\":\"1111111111\","
                + "\"counterpartyName\":\"Sprzedawca 1\"}",
            "{\"ksefNumber\":\"5265877635-20261120-000007123456-AB\",\"subjectType\":\"Subject1\",\"issueDate\":\"2026-11-20\","
                + "\"invoiceType\":\"Vat\",\"currency\":\"PLN\",\"netAmount\":700,\"grossAmount\":700.5,\"vatAmount\":0.5,"
                + "\"permanentStorageDate\":\"2026-11-20T09:07:00.1234567+00:00\",\"invoiceNumber\":\"FV/7\","
                + "\"invoiceHash\":\"\(sale.invoiceHash)\",\"counterpartyType\":\"Nip\",\"counterpartyId\":\"2222222222\","
                + "\"counterpartyName\":\"Nabywca 7\"}",
        ])
        XCTAssertEqual(
            try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json")) as NSDictionary,
            ["Subject2": HWM, "Subject1": HWM, "completeAt": KsefTime.iso(r.clock.now), "since": 2026] as NSDictionary
        )
        XCTAssertEqual(
            try yearSummary(r.snapshotURL),
            ["text": "2026 netto · wydatki 100,00 PLN · przychody 700,00 PLN", "warning": false] as NSDictionary
        )
        XCTAssertEqual(r.logs.value.count, 1)
    }

    func testTheLedgerCostsOneQueryPerSubjectWhenIdle() async {
        let r = rig(invoices: [fakeInvoice(1)])

        _ = await KsefCore.run(r.options)
        let first = await metadataQueries(r)
        _ = await KsefCore.run(r.options)
        let second = await metadataQueries(r)

        XCTAssertEqual(first, 9)
        XCTAssertEqual(second, 12)
    }

    func testTheLedgerPausesBeforeEveryMetadataQueryItSends() async {
        let r = rig(invoices: [fakeInvoice(1)])

        _ = await KsefCore.run(r.options)
        let ledgerQueries = await metadataQueries(r) - 1
        let first = r.clock.sleeps.filter { $0 == 500 }.count
        _ = await KsefCore.run(r.options)
        let idleQueries = await metadataQueries(r) - 1 - ledgerQueries - 1

        XCTAssertEqual(ledgerQueries, 8)
        XCTAssertEqual(first, ledgerQueries)
        XCTAssertEqual(idleQueries, 2)
        XCTAssertEqual(r.clock.sleeps.filter { $0 == 500 }.count, ledgerQueries + idleQueries)
    }

    func testNewInvoicesAreAnnouncedBeforeTheLedgerSendsItsFirstQuery() async {
        let r = rig(invoices: [fakeInvoice(1)])
        let clock = r.clock
        let notifications = r.notifications
        let reportPath = reportURL(r.dataDir).path
        let atFirstLedgerPause = Locked<[String]>([])
        var options = r.options
        options.sleep = { milliseconds in
            if milliseconds == 500 {
                let reported = FileManager.default.fileExists(atPath: reportPath)
                atFirstLedgerPause.update { $0.append("notifications=\(notifications.value.count) report=\(reported)") }
            }
            clock.sleep(milliseconds)
        }

        _ = await KsefCore.run(options)

        XCTAssertEqual(atFirstLedgerPause.value.first, "notifications=1 report=true")
    }

    func testAPartialDownloadSkipsTheLedger() async throws {
        let invoices = [fakeInvoice(1), fakeInvoice(2)]
        let second = invoices[1].metadata.ksefNumber
        let r = rig(invoices: invoices, downloadStatus: { number in
            number == second ? FakeDownloadAnswer(status: 429, headers: ["Retry-After": "900"]) : nil
        })

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .partial)
        let queries = await metadataQueries(r)
        XCTAssertEqual(queries, 1)
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger.jsonl")))
        XCTAssertEqual(try yearSummary(r.snapshotURL), ["text": "2026 · podsumowanie w przygotowaniu", "warning": true] as NSDictionary)
    }

    func testALedgerRateLimitLeavesTheRunCompleteAndSaysSoInTheFooter() async throws {
        let limited = Locked(true)
        let r = rig(invoices: [fakeInvoice(1)], metadataAnswer: { subject in
            limited.value && subject == "Subject1" ? FakeDownloadAnswer(status: 429, headers: ["Retry-After": "900"]) : nil
        })

        let first = await KsefCore.run(r.options)

        XCTAssertEqual(first.status, .complete)
        XCTAssertEqual(first.saved.count, 1)
        XCTAssertNil(first.ledgerProblem, "a rate limit is the expected way a long rebuild pauses")
        XCTAssertEqual(r.notifications.value.map(\.title), ["KSeF: 1 nowa faktura"])
        let report = try text(reportURL(r.dataDir))
        XCTAssertFalse(report.contains("Limit zapytań") || report.contains("podsumowanie"))
        XCTAssertTrue(r.logs.value.contains("ledger Subject1 stopped: Limit zapytań KSeF — trzeba odczekać 900 s."))
        let ledgerState = try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))
        XCTAssertNotNil(ledgerState["Subject2"])
        XCTAssertNil(ledgerState["completeAt"])
        XCTAssertEqual(try yearSummary(r.snapshotURL), ["text": "2026 · podsumowanie w przygotowaniu", "warning": true] as NSDictionary)

        limited.value = false
        _ = await KsefCore.run(r.options)

        XCTAssertEqual(
            try yearSummary(r.snapshotURL), ["text": "2026 netto · wydatki 100,00 PLN · przychody 0,00 PLN", "warning": false] as NSDictionary
        )

        limited.value = true
        let third = await KsefCore.run(r.options)

        XCTAssertEqual(third.status, .complete)
        let footer = try XCTUnwrap(yearSummary(r.snapshotURL))
        XCTAssertTrue((footer["text"] as? String ?? "").hasPrefix("2026 netto (stan na 26.11 08:0"))
        XCTAssertEqual(footer["warning"] as? Bool, true)
        XCTAssertEqual(r.notifications.value.count, 1)
    }

    private func unsummable(_ n: Int) -> FakeInvoice {
        var metadata = fakeInvoice(n).metadata
        metadata.netAmount = nil
        return FakeInvoice(metadata: metadata, xml: Data())
    }

    func testAnInvoiceTheLedgerCannotSumLeavesTheRunCompleteAndIsCounted() async throws {
        let baseline = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)])
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7), unsummable(8)])
        _ = await KsefCore.run(baseline.options)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(summary.saved.count, 1)
        XCTAssertEqual(r.notifications.value.map(\.title), baseline.notifications.value.map(\.title))
        XCTAssertEqual(r.notifications.value.map(\.message), baseline.notifications.value.map(\.message))
        XCTAssertEqual(try text(reportURL(r.dataDir)), try text(reportURL(baseline.dataDir)))
        XCTAssertEqual(try ledgerLines(r.dataDir).count, 2)
        let skipped = "5265877635-20261120-000008123456-AB"
        let ledgerState = try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))
        XCTAssertNotNil(ledgerState["completeAt"])
        XCTAssertEqual(
            ledgerState["skipped"] as? NSArray, [["subjectType": "Subject1", "ksefNumber": skipped]] as NSArray
        )
        XCTAssertEqual(
            try yearSummary(r.snapshotURL),
            ["text": "2026 netto · wydatki 100,00 PLN · przychody 700,00 PLN · pominięte: 1", "warning": true] as NSDictionary
        )
        let reason = "Nieprawidłowe metadane faktury \"\(skipped)\" do podsumowania roku"
        XCTAssertEqual(r.logs.value.filter { $0.hasPrefix("ledger") }, ["ledger Subject1 skipped \"\(skipped)\": \(reason)"])
    }

    func testNoSummaryFromAFolderOfAnotherIdentity() async throws {
        let r = rig(invoices: [fakeInvoice(1)])
        try writeIdentity(r.dataDir, nip: "1111111111", environment: "test")
        let ledgerFile = r.dataDir.appendingPathComponent("ledger.jsonl")
        let existing = Data("{\"ksefNumber\":\"x\"}\n".utf8)
        try existing.write(to: ledgerFile)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertNil(try jsonObject(r.snapshotURL)["yearSummary"])
        XCTAssertEqual(try Data(contentsOf: ledgerFile), existing)
    }

    func testAFailedLoginStillWritesTheSummaryFromDisk() async throws {
        let r = rig(authStatus: FakeAuthStatus(code: 460, description: "Błąd certyfikatu"))

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(try yearSummary(r.snapshotURL), ["text": "2026 · podsumowanie w przygotowaniu", "warning": true] as NSDictionary)

        let withLedger = rig(authStatus: FakeAuthStatus(code: 460, description: "Błąd certyfikatu"))
        try FileManager.default.createDirectory(at: withLedger.dataDir, withIntermediateDirectories: true)
        let ledger = try Ledger.open(dataDir: withLedger.dataDir)
        try ledger.add(ledgerEntry(fakeInvoice(1).metadata, subject: .buyer))
        try ledger.add(ledgerEntry(fakeInvoice(7).metadata, subject: .seller))
        try ledger.writeCheckpoint(.buyer, HWM)
        try ledger.writeCheckpoint(.seller, HWM)
        try ledger.writeCompleteAt(instant("2026-11-25T10:00:00Z"))

        let failed = await KsefCore.run(withLedger.options)

        XCTAssertEqual(failed.status, .failed)
        XCTAssertEqual(
            try yearSummary(withLedger.snapshotURL),
            ["text": "2026 netto (stan na 25.11 11:00) · wydatki 100,00 PLN · przychody 700,00 PLN", "warning": true] as NSDictionary
        )
    }

    func testAnUnreadableLedgerLeavesTheRunCompleteAndSaysSoInTheFooter() async throws {
        let baseline = rig(invoices: [fakeInvoice(1)])
        let r = rig(invoices: [fakeInvoice(1)])
        _ = await KsefCore.run(baseline.options)
        try FileManager.default.createDirectory(at: r.dataDir, withIntermediateDirectories: true)
        try Data(versionTwoIdentity.utf8).write(to: r.dataDir.appendingPathComponent("identity.json"))
        try Data("{\"ksefNumber\":\n".utf8).write(to: r.dataDir.appendingPathComponent("ledger.jsonl"))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(summary.saved.count, 1)
        XCTAssertEqual(r.notifications.value.map(\.title), baseline.notifications.value.map(\.title))
        XCTAssertEqual(r.notifications.value.map(\.message), baseline.notifications.value.map(\.message))
        XCTAssertEqual(try text(reportURL(r.dataDir)), try text(reportURL(baseline.dataDir)))
        XCTAssertTrue(r.logs.value.contains("ledger stopped: Uszkodzony plik ledger.jsonl, linia 1"))
        XCTAssertEqual(
            try yearSummary(r.snapshotURL),
            ["text": "2026 · podsumowanie niedostępne: Uszkodzony plik ledger.jsonl, linia 1", "warning": true] as NSDictionary
        )
    }

    func testADryRunNeverTouchesTheLedger() async {
        let r = rig(invoices: [fakeInvoice(1)], dryRun: true)

        _ = await KsefCore.run(r.options)

        let queries = await metadataQueries(r)
        XCTAssertEqual(queries, 1)
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger.jsonl")))
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-state.json")))
    }

    func testAnExistingFolderKeepsItsFilesAndGainsTheLedger() async throws {
        let r = rig(salesInvoices: [fakeInvoice(7)])
        try writeIdentity(r.dataDir, nip: "5265877635", environment: "test")
        let identity = r.dataDir.appendingPathComponent("identity.json")
        let index = r.dataDir.appendingPathComponent("index.jsonl")
        try Data((try FormatsFixture.load().indexLines.joined(separator: "\n") + "\n").utf8).write(to: index)
        try Data("{\"checkpoint\":\"2026-11-26T05:00:00.0000000+00:00\"}\n".utf8).write(to: r.dataDir.appendingPathComponent("state.json"))
        let indexBefore = try Data(contentsOf: index)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(try text(identity), versionTwoIdentity)
        XCTAssertEqual(try Data(contentsOf: index), indexBefore)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("state.json")), "{\"checkpoint\":\"\(HWM)\",\"indexEntries\":3}\n")
        XCTAssertEqual(
            Set(try FileManager.default.contentsOfDirectory(atPath: r.dataDir.path)),
            ["identity.json", "index.jsonl", "ledger-state.json", "ledger.jsonl", "sales", "sales-index.jsonl", "state.json"]
        )
    }

    private let v1Purchase =
        "{\"ksefNumber\":\"5265877635-20261120-000001123456-AB\",\"subjectType\":\"Subject2\",\"issueDate\":\"2026-11-20\","
        + "\"invoiceType\":\"Vat\",\"currency\":\"PLN\",\"netAmount\":100,\"grossAmount\":100.5,\"vatAmount\":0.5}\n"
    private let v1Sale =
        "{\"ksefNumber\":\"5265877635-20261120-000007123456-AB\",\"subjectType\":\"Subject1\",\"issueDate\":\"2026-11-20\","
        + "\"invoiceType\":\"Vat\",\"currency\":\"PLN\",\"netAmount\":700,\"grossAmount\":700.5,\"vatAmount\":0.5}\n"
    private let v1State = "{\"Subject2\":\"2026-11-26T06:59:00.1234567+00:00\",\"Subject1\":\"2026-11-26T06:59:00.1234567+00:00\",\"completeAt\":\"2026-11-25T10:00:00.000Z\"}\n"

    /// A folder as the installed build left it: a version 1 identity, a checkpoint and its ledger.
    private func prepareV1Folder(_ r: Rig) throws {
        try writeIdentity(r.dataDir, nip: "5265877635", environment: "test")
        try Data("{\"checkpoint\":\"\(HWM)\"}\n".utf8).write(to: r.dataDir.appendingPathComponent("state.json"))
        try Data((v1Purchase + v1Sale).utf8).write(to: r.dataDir.appendingPathComponent("ledger.jsonl"))
        try Data(v1State.utf8).write(to: r.dataDir.appendingPathComponent("ledger-state.json"))
    }

    func testTheUpgradeRenamesAndRebuildsFromThePreviousYear() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)])
        try prepareV1Folder(r)

        let first = await KsefCore.run(r.options)

        XCTAssertEqual(first.status, .complete)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-v1.jsonl")), v1Purchase + v1Sale)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-state-v1.json")), v1State)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("identity.json")), versionTwoIdentity)
        let rebuilt = try ledgerLines(r.dataDir)
        XCTAssertEqual(rebuilt.count, 2)
        XCTAssertTrue(rebuilt.allSatisfy { $0.contains("\"invoiceHash\":") && $0.contains("\"counterpartyType\":") })
        XCTAssertEqual(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["since"] as? Int, 2025)
        let firstQueries = await metadataQueries(r)
        XCTAssertEqual(firstQueries, 17)
        XCTAssertEqual(
            try yearSummary(r.snapshotURL),
            ["text": "2026 netto · wydatki 100,00 PLN · przychody 700,00 PLN", "warning": false] as NSDictionary
        )

        _ = await KsefCore.run(r.options)

        let secondQueries = await metadataQueries(r)
        XCTAssertEqual(secondQueries - firstQueries, 3)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-v1.jsonl")), v1Purchase + v1Sale)
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-v1-2.jsonl")))
    }

    func testABackupNameInUseGetsASuffix() async throws {
        let r = rig(invoices: [fakeInvoice(1)])
        try prepareV1Folder(r)
        try Data("older".utf8).write(to: r.dataDir.appendingPathComponent("ledger-v1.jsonl"))

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-v1.jsonl")), "older")
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-v1-2.jsonl")), v1Purchase + v1Sale)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-state-v1-2.json")), v1State)
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-state-v1.json")))
    }

    func testARateLimitedRebuildResumesThePreviousYearForBothSubjects() async throws {
        let limited = Locked(true)
        let purchaseQueries = Locked(0)
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)], metadataAnswer: { subject in
            guard subject == "Subject2", limited.value else { return nil }
            // The first Subject2 query lists the download; the ledger's third window is the fourth.
            return purchaseQueries.update { count in
                count += 1
                return count == 4 ? FakeDownloadAnswer(status: 429, headers: ["Retry-After": "900"]) : nil
            }
        })
        try prepareV1Folder(r)

        let first = await KsefCore.run(r.options)

        XCTAssertEqual(first.status, .complete)
        XCTAssertEqual(try yearSummary(r.snapshotURL), ["text": "2026 · podsumowanie w przygotowaniu", "warning": true] as NSDictionary)
        let ledgerState = try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))
        XCTAssertEqual(ledgerState["since"] as? Int, 2025)
        let checkpoint = try XCTUnwrap(ledgerState["Subject2"] as? String)
        XCTAssertNil(ledgerState["Subject1"])
        let before = await r.fake.metadataRequests.count

        limited.value = false
        _ = await KsefCore.run(r.options)

        let second = await r.fake.metadataRequests.dropFirst(before)
        XCTAssertEqual(second.first { $0.subject == "Subject1" }?.from, "2025-01-01T00:00:00+01:00")
        XCTAssertTrue(second.contains { $0.subject == "Subject2" && $0.from == checkpoint })
        XCTAssertEqual(
            try yearSummary(r.snapshotURL),
            ["text": "2026 netto · wydatki 100,00 PLN · przychody 700,00 PLN", "warning": false] as NSDictionary
        )
    }

    func testAnInterruptedUpgradeStillRebuildsFromThePreviousYear() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)])
        try writeIdentity(r.dataDir, nip: "5265877635", environment: "test")
        try Data("{\"checkpoint\":\"\(HWM)\"}\n".utf8).write(to: r.dataDir.appendingPathComponent("state.json"))
        try Data((v1Purchase + v1Sale).utf8).write(to: r.dataDir.appendingPathComponent("ledger-v1.jsonl"))
        try Data(v1State.utf8).write(to: r.dataDir.appendingPathComponent("ledger-state-v1.json"))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["since"] as? Int, 2025)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-v1.jsonl")), v1Purchase + v1Sale)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-state-v1.json")), v1State)
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-v1-2.jsonl")))
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("identity.json")), versionTwoIdentity)
        let queries = await metadataQueries(r)
        XCTAssertEqual(queries, 17)
    }

    /// The rebuild's whole contract in one place: backups untouched, the new files complete, nothing announced twice,
    /// and the next run idle (three queries, no second backup).
    private func assertRebuiltOnceThenIdle(
        _ r: Rig, backups: (ledger: String, state: String), queriesBefore: Int = 0, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let first = await KsefCore.run(r.options)

        XCTAssertEqual(first.status, .complete, file: file, line: line)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-v1.jsonl")), backups.ledger, file: file, line: line)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-state-v1.json")), backups.state, file: file, line: line)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("identity.json")), versionTwoIdentity, file: file, line: line)
        XCTAssertEqual(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["since"] as? Int, 2025, file: file, line: line)
        XCTAssertNotNil(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["completeAt"], file: file, line: line)
        let rebuilt = try ledgerLines(r.dataDir)
        XCTAssertEqual(rebuilt.count, 2, file: file, line: line)
        XCTAssertTrue(rebuilt.allSatisfy { $0.contains("\"invoiceHash\":") && $0.contains("\"counterpartyType\":") }, file: file, line: line)
        let firstQueries = await metadataQueries(r)
        XCTAssertEqual(firstQueries - queriesBefore, 17, file: file, line: line)
        let announcedAfterFirst = r.notifications.value.count

        _ = await KsefCore.run(r.options)

        let secondQueries = await metadataQueries(r)
        XCTAssertEqual(secondQueries - firstQueries, 3, file: file, line: line)
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-v1-2.jsonl")), file: file, line: line)
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-state-v1-2.json")), file: file, line: line)
        XCTAssertEqual(r.notifications.value.count, announcedAfterFirst, file: file, line: line)
        XCTAssertEqual(try ledgerLines(r.dataDir).count, 2, file: file, line: line)
    }

    private func prepareFolderWithoutIdentity(_ r: Rig, files: [String: String]) throws {
        try FileManager.default.createDirectory(at: r.dataDir, withIntermediateDirectories: true)
        try Data("{\"checkpoint\":\"\(HWM)\"}\n".utf8).write(to: r.dataDir.appendingPathComponent("state.json"))
        for (name, content) in files { try Data(content.utf8).write(to: r.dataDir.appendingPathComponent(name)) }
    }

    func testAFolderWithLedgerFilesAndNoIdentityIsRebuiltOnce() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)], announceMarkURL: root.appendingPathComponent("mark-b.json"))
        try prepareFolderWithoutIdentity(r, files: ["ledger.jsonl": v1Purchase + v1Sale, "ledger-state.json": v1State])

        try await assertRebuiltOnceThenIdle(r, backups: (v1Purchase + v1Sale, v1State))
    }

    func testAFolderWithOnlyALedgerFileAndNoIdentityIsRebuiltOnce() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)])
        try prepareFolderWithoutIdentity(r, files: ["ledger.jsonl": v1Purchase + v1Sale])

        let first = await KsefCore.run(r.options)

        XCTAssertEqual(first.status, .complete)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-v1.jsonl")), v1Purchase + v1Sale)
        XCTAssertEqual(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["since"] as? Int, 2025)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("identity.json")), versionTwoIdentity)
        let firstQueries = await metadataQueries(r)
        XCTAssertEqual(firstQueries, 17)
        _ = await KsefCore.run(r.options)
        let secondQueries = await metadataQueries(r)
        XCTAssertEqual(secondQueries - firstQueries, 3)
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-v1-2.jsonl")))
    }

    func testAVersionTwoFolderWhoseLedgerStateLostSinceIsRebuiltOnce() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)], announceMarkURL: root.appendingPathComponent("mark-c.json"))
        try prepareFolderWithoutIdentity(r, files: [
            "identity.json": versionTwoIdentity, "ledger.jsonl": v1Purchase + v1Sale, "ledger-state.json": v1State,
        ])

        try await assertRebuiltOnceThenIdle(r, backups: (v1Purchase + v1Sale, v1State))
    }

    func testAnOlderBuildThatWroteIntoAVersionTwoFolderIsRebuiltWithNamesAndSalesXml() async throws {
        let r = rig(invoices: [fakeInvoice(1), fakeInvoice(2)], salesInvoices: [fakeInvoice(7)])
        try prepareFolderWithoutIdentity(r, files: ["identity.json": versionTwoIdentity, "ledger-state.json": v1State])
        let purchaseTwo = String(v1Purchase.replacingOccurrences(of: "000001123456", with: "000002123456"))
        let scratch = try temporaryDirectory()
        try Ledger.open(dataDir: scratch).add(ledgerEntry(fakeInvoice(1).metadata, subject: .buyer))
        let v2Line = try text(scratch.appendingPathComponent("ledger.jsonl"))
        try Data((v2Line + purchaseTwo + v1Sale).utf8).write(to: r.dataDir.appendingPathComponent("ledger.jsonl"))
        XCTAssertNil(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["since"])

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertNil(summary.salesProblem)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-v1.jsonl")), v2Line + purchaseTwo + v1Sale)
        let rebuilt = try ledgerLines(r.dataDir)
        XCTAssertEqual(rebuilt.count, 3)
        XCTAssertTrue(rebuilt.allSatisfy { $0.contains("\"invoiceHash\":") && $0.contains("\"counterpartyName\":") })
        XCTAssertEqual(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["since"] as? Int, 2025)
        let saleXml = r.dataDir.appendingPathComponent("sales/2026/11/\(fakeInvoice(7).metadata.ksefNumber).xml")
        XCTAssertEqual(try Data(contentsOf: saleXml), fakeInvoice(7).xml)
    }

    func testAVersionTwoFolderWithItsSinceIsNeverRebuilt() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)])
        try prepareFolderWithoutIdentity(r, files: [
            "identity.json": versionTwoIdentity,
            "ledger-state.json": String(v1State.dropLast(2)) + ",\"since\":2025}\n",
        ])

        _ = await KsefCore.run(r.options)

        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-state-v1.json")))
        XCTAssertEqual(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["since"] as? Int, 2025)
    }

    func testACrashBetweenTheTwoRenamesStillRebuildsAndKeepsTheBackupNamesTogether() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)])
        try writeIdentity(r.dataDir, nip: "5265877635", environment: "test")
        try Data("{\"checkpoint\":\"\(HWM)\"}\n".utf8).write(to: r.dataDir.appendingPathComponent("state.json"))
        try Data((v1Purchase + v1Sale).utf8).write(to: r.dataDir.appendingPathComponent("ledger.jsonl"))
        try Data(v1State.utf8).write(to: r.dataDir.appendingPathComponent("ledger-state-v1.json"))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-v1.jsonl")), v1Purchase + v1Sale)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-state-v1.json")), v1State)
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-v1-2.jsonl")))
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-state-v1-2.json")))
        XCTAssertEqual(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["since"] as? Int, 2025)
        let queries = await metadataQueries(r)
        XCTAssertEqual(queries, 17)
        XCTAssertEqual(try ledgerLines(r.dataDir).count, 2)
    }

    private let versionOneIdentity = "{\"nip\":\"5265877635\",\"environment\":\"test\"}\n"

    func testALedgerMetadataErrorIsReportedAndLeavesTheRunComplete() async throws {
        let failing = Locked(true)
        let r = rig(invoices: [fakeInvoice(1)], metadataAnswer: { subject in
            failing.value && subject == "Subject1" ? FakeDownloadAnswer(status: 500, body: "boom") : nil
        })

        let first = await KsefCore.run(r.options)

        XCTAssertEqual(first.status, .complete)
        XCTAssertEqual(first.saved.count, 1)
        XCTAssertEqual(r.notifications.value.map(\.title), ["KSeF: 1 nowa faktura"])
        let problem = try XCTUnwrap(first.ledgerProblem)
        XCTAssertTrue(problem.hasPrefix("KSeF odpowiedział 500 na POST"), problem)
        XCTAssertTrue(r.logs.value.contains("ledger Subject1 stopped: \(problem)"))
        XCTAssertNil(first.salesProblem)

        failing.value = false
        let second = await KsefCore.run(r.options)

        XCTAssertEqual(second.status, .complete)
        XCTAssertNil(second.ledgerProblem, "a clean ledger step clears it")
    }

    func testALedgerWarningSurvivesARateLimitedRunAndGoesWhenTheStepCompletes() async throws {
        let mode = Locked("error")
        let r = rig(invoices: [fakeInvoice(1)], metadataAnswer: { subject in
            guard subject == "Subject1" else { return nil }
            switch mode.value {
            case "error": return FakeDownloadAnswer(status: 500, body: "boom")
            case "limited": return FakeDownloadAnswer(status: 429, headers: ["Retry-After": "900"])
            default: return nil
            }
        })

        let first = await KsefCore.run(r.options)
        let shown = nextLedgerProblem(previous: nil, after: first)
        XCTAssertNotNil(shown)
        XCTAssertFalse(first.ledgerCompleted)

        mode.value = "limited"
        let second = await KsefCore.run(r.options)
        XCTAssertNil(second.ledgerProblem)
        XCTAssertFalse(second.ledgerCompleted)
        XCTAssertEqual(nextLedgerProblem(previous: shown, after: second), shown, "a rate-limited step has not caught the ledger up")

        mode.value = "clean"
        let third = await KsefCore.run(r.options)
        XCTAssertTrue(third.ledgerCompleted)
        XCTAssertNil(nextLedgerProblem(previous: shown, after: third))
    }

    func testALedgerStepThatOutlivesTheAccessTokenStopsQuietlyAndTheNextRunFinishes() async throws {
        let clock = Locked<FakeClock?>(nil)
        let calls = Locked(0)
        let r = rig(invoices: [fakeInvoice(1)], metadataAnswer: { _ in
            // The fourth query, the third of the ledger, is answered so late that the token is about to expire.
            if calls.update({ $0 += 1; return $0 }) == 4 { clock.value?.sleep(870_000) }
            return nil
        })
        clock.value = r.clock

        let first = await KsefCore.run(r.options)

        XCTAssertEqual(first.status, .complete)
        XCTAssertNil(first.ledgerProblem)
        XCTAssertFalse(first.ledgerCompleted)
        let queries = await metadataQueries(r)
        XCTAssertEqual(queries, 4, "no query goes out with the token about to expire")
        XCTAssertTrue(r.logs.value.contains("ledger stopped: token expires soon"))
        XCTAssertNil(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["completeAt"])
        XCTAssertEqual(nextLedgerProblem(previous: nil, after: first), nil)

        let second = await KsefCore.run(r.options)

        XCTAssertTrue(second.ledgerCompleted)
        XCTAssertNotNil(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["completeAt"])
        XCTAssertEqual(
            try yearSummary(r.snapshotURL), ["text": "2026 netto · wydatki 100,00 PLN · przychody 0,00 PLN", "warning": false] as NSDictionary
        )
    }

    func testARebuildWhoseRenameFailsIsReportedAndKeepsTheAnnouncement() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)], announceMarkURL: root.appendingPathComponent("mark-ledger-problem.json"))
        try prepareFolderWithoutIdentity(r, files: [
            "identity.json": versionTwoIdentity, "ledger.jsonl": v1Purchase + v1Sale, "ledger-state.json": v1State,
        ])
        let ledgerPath = r.dataDir.appendingPathComponent("ledger.jsonl").path
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: ledgerPath)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: ledgerPath) }

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(summary.saved.count, 1)
        XCTAssertEqual(r.notifications.value.map(\.title), ["KSeF: 1 nowa faktura"])
        let problem = try XCTUnwrap(summary.ledgerProblem)
        XCTAssertTrue(r.logs.value.contains("ledger stopped: \(problem)"))
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: ledgerPath)

        let next = await KsefCore.run(r.options)

        XCTAssertEqual(next.status, .complete)
        XCTAssertNil(next.ledgerProblem, "the next run finishes the rebuild")
    }

    func testAVersionTwoRebuildThatStopsAfterTheStateRenameFinishesAtTheNextRun() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)], announceMarkURL: root.appendingPathComponent("mark-d.json"))
        try prepareFolderWithoutIdentity(r, files: [
            "identity.json": versionTwoIdentity, "ledger.jsonl": v1Purchase + v1Sale, "ledger-state.json": v1State,
        ])
        let ledgerPath = r.dataDir.appendingPathComponent("ledger.jsonl").path
        // An immutable ledger makes the second rename fail, which stops the upgrade where a crash would.
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: ledgerPath)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: ledgerPath) }

        let stopped = await KsefCore.run(r.options)

        XCTAssertEqual(stopped.status, .complete)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("identity.json")), versionOneIdentity)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-state-v1.json")), v1State)
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-state.json")))
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger.jsonl")), v1Purchase + v1Sale)
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: ledgerPath)
        let queriesBefore = await metadataQueries(r)

        try await assertRebuiltOnceThenIdle(r, backups: (v1Purchase + v1Sale, v1State), queriesBefore: queriesBefore)
    }

    func testARebuildStoppedAfterTheStateRenameWithTheMarkerAlreadyVersionOneFinishes() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)], announceMarkURL: root.appendingPathComponent("mark-e.json"))
        try prepareFolderWithoutIdentity(r, files: [
            "identity.json": versionOneIdentity, "ledger.jsonl": v1Purchase + v1Sale, "ledger-state-v1.json": v1State,
        ])

        try await assertRebuiltOnceThenIdle(r, backups: (v1Purchase + v1Sale, v1State))
    }

    func testARebuildStoppedAfterBothRenamesWithTheMarkerAlreadyVersionOneFinishes() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)], announceMarkURL: root.appendingPathComponent("mark-f.json"))
        try prepareFolderWithoutIdentity(r, files: [
            "identity.json": versionOneIdentity, "ledger-v1.jsonl": v1Purchase + v1Sale, "ledger-state-v1.json": v1State,
        ])

        try await assertRebuiltOnceThenIdle(r, backups: (v1Purchase + v1Sale, v1State))
    }

    func testDeletingBothLedgerFilesOfAVersionTwoFolderWithBackupsRestartsFromTheCurrentYear() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)])
        try prepareFolderWithoutIdentity(r, files: [
            "identity.json": versionTwoIdentity, "ledger-v1.jsonl": v1Purchase + v1Sale, "ledger-state-v1.json": v1State,
        ])

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["since"] as? Int, 2026)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-v1.jsonl")), v1Purchase + v1Sale)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-state-v1.json")), v1State)
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-v1-2.jsonl")))
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-state-v1-2.json")))
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("identity.json")), versionTwoIdentity)
        let queries = await metadataQueries(r)
        XCTAssertEqual(queries, 9)
    }

    func testTheRebuildOnNewYearsDayStartsAtThePreviousYear() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)], start: instant("2027-01-01T10:00:00Z"))
        try prepareV1Folder(r)

        let first = await KsefCore.run(r.options)

        XCTAssertEqual(first.status, .complete)
        XCTAssertEqual(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["since"] as? Int, 2026)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-v1.jsonl")), v1Purchase + v1Sale)
        let firstQueries = await metadataQueries(r)
        XCTAssertEqual(firstQueries, 11)

        _ = await KsefCore.run(r.options)

        let secondQueries = await metadataQueries(r)
        XCTAssertEqual(secondQueries - firstQueries, 3)
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-v1-2.jsonl")))
    }

    func testNoUpgradeAfterAFailedLoginOrInADryRun() async throws {
        let failed = rig(authStatus: FakeAuthStatus(code: 460, description: "Błąd certyfikatu"))
        let dry = rig(invoices: [fakeInvoice(1)], dryRun: true)
        for r in [failed, dry] {
            try prepareV1Folder(r)
            let identityBefore = try Data(contentsOf: r.dataDir.appendingPathComponent("identity.json"))

            _ = await KsefCore.run(r.options)

            XCTAssertEqual(try Data(contentsOf: r.dataDir.appendingPathComponent("identity.json")), identityBefore)
            XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger.jsonl")), v1Purchase + v1Sale)
            XCTAssertEqual(try text(r.dataDir.appendingPathComponent("ledger-state.json")), v1State)
            XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-v1.jsonl")))
            XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-state-v1.json")))
        }
    }

    func testANewFolderStartsAtVersionTwoWithoutRebuild() async throws {
        let r = rig(invoices: [fakeInvoice(1)])

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("identity.json")), versionTwoIdentity)
        XCTAssertEqual(try jsonObject(r.dataDir.appendingPathComponent("ledger-state.json"))["since"] as? Int, 2026)
        let queries = await metadataQueries(r)
        XCTAssertEqual(queries, 9)
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("ledger-v1.jsonl")))
    }

    private func salesIndexLine(_ n: Int, savedAt: Date) -> String {
        SalesIndexEntry(
            ksefNumber: "5265877635-20261101-\(String(format: "%06X", n))123456-AB", invoiceNumber: "FS/\(n)", issueDate: "2026-11-01",
            buyerType: "Nip", buyerId: "2222222222", buyerName: nil, grossAmount: 1, currency: "PLN",
            permanentStorageDate: "2026-11-01T09:00:00.0000000+00:00", invoiceHash: "h", file: "sales/2026/11/\(n).xml", savedAt: KsefTime.iso(savedAt)
        ).jsonLine
    }

    private func writeSalesIndex(_ r: Rig, _ text: String) throws {
        try FileManager.default.createDirectory(at: r.dataDir, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: r.dataDir.appendingPathComponent("sales-index.jsonl"))
    }

    func testSalesComeAfterThePurchaseAnnouncementAndOnlyAfterACompleteDownload() async throws {
        let box = Locked<FakeKsef?>(nil)
        let requestsAtNotify = Locked<Int?>(nil)
        let r = rig(invoices: [fakeInvoice(1), fakeInvoice(2)], salesInvoices: [fakeInvoice(7), fakeInvoice(8)], notify: { _, _ in
            requestsAtNotify.value = await box.value?.requests.count
        })
        box.value = r.fake

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertNil(summary.salesProblem)
        let paths = await r.fake.requests.map(\.path)
        func positions(_ ns: [Int]) -> [Int] {
            ns.compactMap { n in paths.firstIndex(of: "/invoices/ksef/\(fakeInvoice(n).metadata.ksefNumber)") }
        }
        XCTAssertEqual(positions([1, 2]).count, 2)
        XCTAssertEqual(positions([7, 8]).count, 2)
        let lastPurchase = try XCTUnwrap(positions([1, 2]).max())
        let firstSale = try XCTUnwrap(positions([7, 8]).min())
        XCTAssertGreaterThan(firstSale, lastPurchase)
        XCTAssertGreaterThanOrEqual(firstSale, try XCTUnwrap(requestsAtNotify.value))
        for n in [7, 8] {
            XCTAssertEqual(
                try Data(contentsOf: r.dataDir.appendingPathComponent("sales/2026/11/\(fakeInvoice(n).metadata.ksefNumber).xml")),
                fakeInvoice(n).xml
            )
        }

        let partialRig = rig(
            invoices: [fakeInvoice(1), fakeInvoice(2)], salesInvoices: [fakeInvoice(7)],
            downloadStatus: { $0 == fakeInvoice(2).metadata.ksefNumber ? FakeDownloadAnswer(status: 429, headers: ["Retry-After": "900"]) : nil }
        )
        let partial = await KsefCore.run(partialRig.options)
        XCTAssertEqual(partial.status, .partial)
        let partialPaths = await partialRig.fake.ksefRequests
        XCTAssertFalse(partialPaths.contains { $0.hasSuffix(fakeInvoice(7).metadata.ksefNumber) })
        XCTAssertFalse(exists(partialRig.dataDir.appendingPathComponent("sales")))
    }

    func testTheWidgetIsToldOnceAndBeforeTheFirstSalesDownload() async throws {
        let sale = fakeInvoice(7).metadata.ksefNumber
        let told = Locked<Int>(0)
        let toldAtSale = Locked<[Int]>([])
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)], downloadStatus: { number in
            if number == sale { toldAtSale.update { $0.append(told.value) } }
            return nil
        })
        var options = r.options
        options.snapshotWritten = { told.update { $0 += 1 } }

        let summary = await KsefCore.run(options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(told.value, 1)
        XCTAssertEqual(toldAtSale.value, [1])
    }

    func testTheSnapshotIsWrittenBeforeTheSalesStepAndASalesFailureLeavesItAlone() async throws {
        let sale = fakeInvoice(7).metadata.ksefNumber
        let snapshotURL = Locked<URL?>(nil)
        let seenAtSale = Locked<[Data?]>([])
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)], downloadStatus: { number in
            guard number == sale else { return nil }
            seenAtSale.update { $0.append(snapshotURL.value.flatMap { try? Data(contentsOf: $0) }) }
            return FakeDownloadAnswer(status: 200, body: "tampered")
        })
        snapshotURL.value = r.snapshotURL

        let summary = await KsefCore.run(r.options)

        XCTAssertNotNil(summary.salesProblem)
        let atSale = try XCTUnwrap(seenAtSale.value.first ?? nil)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: atSale) as? [String: Any])
        XCTAssertEqual(object["status"] as? String, "complete")
        XCTAssertEqual((object["invoices"] as? [[String: Any]])?.count, 1)
        XCTAssertNotNil(object["yearSummary"])
        XCTAssertEqual(try Data(contentsOf: r.snapshotURL), atSale)
    }

    func testSalesAreNeverAnnounced() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7), fakeInvoice(8)])

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.saved.count, 1)
        XCTAssertEqual(r.notifications.value.map(\.title), ["KSeF: 1 nowa faktura"])
        let report = try text(reportURL(r.dataDir))
        XCTAssertTrue(report.contains("FV/1"))
        XCTAssertFalse(report.contains("FV/7") || report.contains("FV/8"))
        let rows = try XCTUnwrap(jsonObject(r.snapshotURL)["invoices"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(try indexLines(r.dataDir).count, 1)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("sales-index.jsonl")).split(separator: "\n").count, 2)

        _ = await KsefCore.run(r.options)
        XCTAssertEqual(r.notifications.value.count, 1)
    }

    func testTheHourlyCapCountsSales() async throws {
        let r = rig(invoices: (1...20).map(fakeInvoice))
        try writeSalesIndex(r, (1...50).map { salesIndexLine($0, savedAt: START.addingTimeInterval(-600)) }.joined())

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .partial)
        XCTAssertEqual(summary.reason, "Limit 60 pobrań na godzinę.")
        XCTAssertEqual(summary.saved.count, 10)
        XCTAssertEqual(try indexLines(r.dataDir).count, 10)
    }

    func testAnUnreadableSalesIndexLeavesPurchasesHalfTheHourlyCap() async throws {
        let r = rig(invoices: (1...40).map(fakeInvoice))
        try writeSalesIndex(r, "{\"ksefNumber\":\"x\"}\n")

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .partial)
        XCTAssertEqual(summary.reason, "Limit 30 pobrań na godzinę.")
        XCTAssertEqual(summary.saved.count, 30)
        XCTAssertEqual(try indexLines(r.dataDir).count, 30)
    }

    func testSalesIndexLinesFromTheFutureDoNotBlockDownloads() async throws {
        let r = rig(invoices: (1...5).map(fakeInvoice))
        try writeSalesIndex(r, (1...60).map { salesIndexLine($0, savedAt: START.addingTimeInterval(86_400)) }.joined())

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(summary.saved.count, 5)
    }

    func testASalesDownloadProblemReachesTheSummaryButNeverTheRunOutcome() async throws {
        let sale = fakeInvoice(7).metadata.ksefNumber
        let r = rig(salesInvoices: [fakeInvoice(7)], downloadStatus: { $0 == sale ? FakeDownloadAnswer(status: 200, body: "tampered") : nil })

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(summary.salesProblem, "Skrót pobranej faktury \(sale) nie zgadza się z metadanymi KSeF")
        XCTAssertEqual(r.notifications.value.count, 0)
        XCTAssertFalse(exists(reportURL(r.dataDir)))
        XCTAssertEqual(try jsonObject(r.snapshotURL)["status"] as? String, "complete")
        XCTAssertTrue(r.logs.value.contains("sales skipped \(quoted(sale)): Skrót pobranej faktury \(sale) nie zgadza się z metadanymi KSeF"))
    }

    func testSalesInvoicesThatFailedBeforeAreTriedAfterTheNewerOnes() async throws {
        let sales = (1...6).map(fakeInvoice)
        let failing = Set(sales.prefix(3).map(\.metadata.ksefNumber))
        let stillFailing = Locked(true)
        let r = rig(salesInvoices: sales, downloadStatus: { number in
            stillFailing.value && failing.contains(number) ? FakeDownloadAnswer(status: 200, body: "tampered") : nil
        })
        func order(since: Int) async -> [String] {
            await r.fake.ksefRequests.dropFirst(since).map { String($0.dropFirst("/invoices/ksef/".count)) }
        }
        func saleFile(_ n: Int) -> URL { r.dataDir.appendingPathComponent("sales/2026/11/\(sales[n - 1].metadata.ksefNumber).xml") }

        let first = await KsefCore.run(r.options)

        XCTAssertEqual(first.salesSkipped, sales.prefix(3).map(\.metadata.ksefNumber))
        let firstOrder = await order(since: 0)
        XCTAssertEqual(firstOrder, sales.prefix(3).map(\.metadata.ksefNumber))
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("sales")))

        var options = r.options
        options.salesFailedBefore = Set(first.salesSkipped)
        let secondStart = await r.fake.ksefRequests.count

        let second = await KsefCore.run(options)

        let secondOrder = await order(since: secondStart)
        XCTAssertEqual(secondOrder, (sales.suffix(3) + sales.prefix(3)).map(\.metadata.ksefNumber))
        XCTAssertEqual(second.salesSkipped, sales.prefix(3).map(\.metadata.ksefNumber))
        for n in 4...6 { XCTAssertEqual(try Data(contentsOf: saleFile(n)), sales[n - 1].xml) }
        XCTAssertFalse(exists(saleFile(1)))

        stillFailing.value = false
        let thirdStart = await r.fake.ksefRequests.count

        let third = await KsefCore.run(options)

        let thirdOrder = await order(since: thirdStart)
        XCTAssertEqual(thirdOrder, sales.prefix(3).map(\.metadata.ksefNumber))
        XCTAssertEqual(third.salesSkipped, [])
        XCTAssertNil(third.salesProblem)
        for n in 1...3 { XCTAssertEqual(try Data(contentsOf: saleFile(n)), sales[n - 1].xml) }
    }

    func testTheSalesFailureMemoryNeverReordersThePurchases() async throws {
        let purchases = [fakeInvoice(1), fakeInvoice(2)]
        let r = rig(invoices: purchases)
        var options = r.options
        options.salesFailedBefore = [purchases[0].metadata.ksefNumber]

        let summary = await KsefCore.run(options)

        XCTAssertEqual(summary.saved.map(\.ksefNumber), purchases.map(\.metadata.ksefNumber))
        let requested = await r.fake.ksefRequests
        XCTAssertEqual(requested, purchases.map { "/invoices/ksef/\($0.metadata.ksefNumber)" })
    }

    func testAnUnreadableSalesIndexNeverBlocksPurchases() async throws {
        let r = rig(invoices: [fakeInvoice(1)], salesInvoices: [fakeInvoice(7)])
        try writeSalesIndex(r, "{\"ksefNumber\":\"x\"}\n")

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(summary.saved.count, 1)
        XCTAssertEqual(summary.salesProblem, "Uszkodzony plik sales-index.jsonl, linia 1")
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("sales-index.jsonl")), "{\"ksefNumber\":\"x\"}\n")
        XCTAssertFalse(exists(r.dataDir.appendingPathComponent("sales")))
    }

    func testATornSalesIndexLineIsNotedInTheReport() async throws {
        let r = rig()
        try writeSalesIndex(r, salesIndexLine(1, savedAt: START.addingTimeInterval(-7200)) + "{\"ksefNumber\":")

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains("Usunięto uszkodzoną ostatnią linię pliku sales-index.jsonl."))
        XCTAssertEqual(r.notifications.value.count, 0)
        XCTAssertEqual(try text(r.dataDir.appendingPathComponent("sales-index.jsonl")), salesIndexLine(1, savedAt: START.addingTimeInterval(-7200)))
    }

    private let setupMessage = "Brak hasła klucza w Pęku kluczy (usługa local.ksef-daily-fetch.KsefWidget, konto key-password)"

    func testSetupFailureNotifiesAndWritesAFailedSnapshot() async throws {
        let url = try temporaryDirectory().appendingPathComponent("widget.json")
        let notifications = Locked<[(title: String, message: String)]>([])

        await reportSetupFailure(
            setupMessage, snapshotURL: url, certificateURL: nil, now: START,
            notify: { title, message in notifications.update { $0.append((title, message)) } }, log: { _ in }
        )

        XCTAssertEqual(notifications.value.count, 1)
        XCTAssertEqual(notifications.value[0].title, "KSeF: błąd pobierania faktur")
        XCTAssertEqual(notifications.value[0].message, setupMessage)
        let written = try jsonObject(url)
        XCTAssertEqual(written["status"] as? String, "failed")
        XCTAssertEqual(written["reason"] as? String, setupMessage)
        XCTAssertEqual(written["failureKey"] as? String, setupMessage)
        XCTAssertEqual((written["invoices"] as? [Any])?.count, 0)
    }

    func testARepeatedSetupFailureNotifiesOnce() async throws {
        let url = try temporaryDirectory().appendingPathComponent("widget.json")
        let notifications = Locked<[(title: String, message: String)]>([])
        let logs = Locked<[String]>([])

        for _ in 0..<2 {
            await reportSetupFailure(
                setupMessage, snapshotURL: url, certificateURL: nil, now: START,
                notify: { title, message in notifications.update { $0.append((title, message)) } },
                log: { line in logs.update { $0.append(line) } }
            )
        }

        XCTAssertEqual(notifications.value.count, 1)
        XCTAssertTrue(logs.value.contains { $0.contains("repeated failure, notification skipped") })
    }

    private func previousSnapshot(at url: URL, notice: String? = "Certyfikat KSeF wygasa 26.12.2026 19:29 — wybierz nowy w Ustawieniach.") throws {
        let entries = [1, 2].map { n in
            IndexEntry(
                ksefNumber: "K\(n)", invoiceNumber: "FV/\(n)", issueDate: "2026-11-20", sellerNip: "1111111111", sellerName: "Sprzedawca \(n)",
                grossAmount: 1230, currency: "PLN", permanentStorageDate: "2026-11-20T09:00:00.1234567+00:00",
                invoiceHash: "UtQp9Gpc51y+u3xApZjIjgkpZ01js+J8KflSPW8WzIE=", file: "invoices/2026/11/K\(n).xml", savedAt: "2026-11-26T12:00:00.000Z"
            )
        }
        try writeSnapshot(
            buildSnapshot(
                status: .complete, reason: nil, failureKey: nil, invoices: entries.map { widgetInvoice($0, .test) }, now: START.addingTimeInterval(-3600),
                yearSummary: YearSummaryLine(text: "2026 netto · wydatki 43,60 PLN · przychody 0,00 PLN", warning: false), credentialNotice: notice
            ),
            to: url
        )
    }

    func testASetupFailureKeepsAllPreviousRows() async throws { try await assertASetupFailureKeeps(rows: 12) }

    func testASetupFailureKeepsAHundredPreviousRows() async throws { try await assertASetupFailureKeeps(rows: 100) }

    private func assertASetupFailureKeeps(rows: Int) async throws {
        let url = try temporaryDirectory().appendingPathComponent("widget.json")
        let entries = (1...rows).map { n in
            IndexEntry(
                ksefNumber: "K\(n)", invoiceNumber: "FV/\(n)", issueDate: "2026-11-20", sellerNip: "1111111111", sellerName: "Sprzedawca \(n)",
                grossAmount: 1230, currency: "PLN", permanentStorageDate: "2026-11-20T09:00:00.1234567+00:00",
                invoiceHash: "UtQp9Gpc51y+u3xApZjIjgkpZ01js+J8KflSPW8WzIE=", file: "invoices/2026/11/K\(n).xml", savedAt: "2026-11-26T12:00:00.000Z"
            )
        }
        try writeSnapshot(
            buildSnapshot(
                status: .complete, reason: nil, failureKey: nil, invoices: entries.map { widgetInvoice($0, .test) },
                now: START.addingTimeInterval(-3600), limit: rows
            ),
            to: url
        )
        let before = try XCTUnwrap(try jsonObject(url)["invoices"] as? [[String: Any]]).map { $0["ksefNumber"] as? String }
        XCTAssertEqual(before.count, rows)

        await reportSetupFailure(setupMessage, snapshotURL: url, certificateURL: nil, now: START, notify: { _, _ in }, log: { _ in })

        let after = try XCTUnwrap(try jsonObject(url)["invoices"] as? [[String: Any]]).map { $0["ksefNumber"] as? String }
        XCTAssertEqual(after, before)
    }

    func testASetupFailureKeepsThePreviousRowsAndSummary() async throws {
        let url = try temporaryDirectory().appendingPathComponent("widget.json")
        try previousSnapshot(at: url)
        let before = try jsonObject(url)

        await reportSetupFailure(setupMessage, snapshotURL: url, certificateURL: nil, now: START, notify: { _, _ in }, log: { _ in })

        let after = try jsonObject(url)
        XCTAssertEqual(after["status"] as? String, "failed")
        XCTAssertEqual(after["reason"] as? String, setupMessage)
        XCTAssertEqual(after["failureKey"] as? String, setupMessage)
        XCTAssertEqual(after["updatedAt"] as? String, KsefTime.iso(START))
        for key in ["invoices", "yearSummary"] {
            XCTAssertEqual(NSDictionary(dictionary: [key: try XCTUnwrap(after[key])]), NSDictionary(dictionary: [key: try XCTUnwrap(before[key])]), key)
        }
        let decoded = try SnapshotFile.decode(Data(contentsOf: url))
        XCTAssertEqual(decoded.status, .failed)
        XCTAssertEqual(decoded.invoices.map(\.ksefNumber), ["K2", "K1"])
        XCTAssertEqual(decoded.yearSummary?.text, "2026 netto · wydatki 43,60 PLN · przychody 0,00 PLN")
    }

    private func previousSnapshotWithTwelveSavedToday(at url: URL) throws {
        let entries = (1...12).map { n in
            IndexEntry(
                ksefNumber: "K\(n)", invoiceNumber: "FV/\(n)", issueDate: "2026-11-20", sellerNip: "1111111111", sellerName: "Sprzedawca \(n)",
                grossAmount: 1230, currency: "PLN", permanentStorageDate: "2026-11-20T09:00:00.1234567+00:00",
                invoiceHash: "UtQp9Gpc51y+u3xApZjIjgkpZ01js+J8KflSPW8WzIE=", file: "invoices/2026/11/K\(n).xml", savedAt: "2026-11-26T05:00:00.000Z"
            )
        }
        try writeSnapshot(
            buildSnapshot(
                status: .complete, reason: nil, failureKey: nil, invoices: entries.map { widgetInvoice($0, .test) },
                now: START.addingTimeInterval(-3600)
            ),
            to: url
        )
        let written = try jsonObject(url)
        XCTAssertEqual(written["savedToday"] as? Int, 12)
        XCTAssertEqual((written["invoices"] as? [Any])?.count, 8)
    }

    func testASetupFailureOnTheSameDayKeepsTheSavedTodayCount() async throws {
        let url = try temporaryDirectory().appendingPathComponent("widget.json")
        try previousSnapshotWithTwelveSavedToday(at: url)

        await reportSetupFailure(setupMessage, snapshotURL: url, certificateURL: nil, now: START, notify: { _, _ in }, log: { _ in })

        XCTAssertEqual(try jsonObject(url)["savedToday"] as? Int, 12)
    }

    func testASetupFailureOnTheNextDayRecountsSavedToday() async throws {
        let url = try temporaryDirectory().appendingPathComponent("widget.json")
        try previousSnapshotWithTwelveSavedToday(at: url)

        await reportSetupFailure(setupMessage, snapshotURL: url, certificateURL: nil, now: START.addingTimeInterval(86_400), notify: { _, _ in }, log: { _ in })

        let written = try jsonObject(url)
        XCTAssertEqual(written["today"] as? String, warsawDay(START.addingTimeInterval(86_400)))
        XCTAssertEqual(written["savedToday"] as? Int, 0)
    }

    func testASetupFailureWithoutAUsablePreviousSnapshotWritesNoRows() async throws {
        let folder = try temporaryDirectory()
        for previous in [nil, "{\"status\":\"complete\"", "null", "[1,2]", "{\"invoices\":\"x\",\"yearSummary\":3,\"credentialNotice\":4}"] {
            let url = folder.appendingPathComponent("widget-\(UUID().uuidString).json")
            if let previous { try Data(previous.utf8).write(to: url) }

            await reportSetupFailure(setupMessage, snapshotURL: url, certificateURL: nil, now: START, notify: { _, _ in }, log: { _ in })

            let written = try jsonObject(url)
            XCTAssertEqual(written["status"] as? String, "failed", previous ?? "none")
            XCTAssertEqual((written["invoices"] as? [Any])?.count, 0, previous ?? "none")
            XCTAssertNil(written["yearSummary"], previous ?? "none")
            XCTAssertNil(written["credentialNotice"], previous ?? "none")
        }
    }

    private func previousSnapshotWithAStaleNotice(at url: URL, expired: Bool) throws {
        try writeSnapshot(
            buildSnapshot(
                status: .complete, reason: nil, failureKey: nil, invoices: [], now: START.addingTimeInterval(-3600),
                credentialNotice: "Certyfikat KSeF \(expired ? "wygasł" : "wygasa") 26.12.2026 19:29 — wybierz nowy w Ustawieniach.",
                credentialExpired: expired
            ),
            to: url
        )
    }

    func testASetupFailureMarksACertificateThatExpiredSinceThePreviousSnapshot() async throws {
        let url = try temporaryDirectory().appendingPathComponent("widget.json")
        try previousSnapshotWithAStaleNotice(at: url, expired: false)
        let notAfter = try certificateNotAfter()

        await reportSetupFailure(
            setupMessage, snapshotURL: url, certificateURL: files.certificateURL, now: notAfter.addingTimeInterval(3600),
            notify: { _, _ in }, log: { _ in }
        )

        let written = try jsonObject(url)
        let validity = try XCTUnwrap(credentialValidity(certificateURL: files.certificateURL, now: notAfter.addingTimeInterval(3600)))
        XCTAssertEqual(written["credentialNotice"] as? String, credentialSnapshotNotice(validity))
        XCTAssertTrue(try XCTUnwrap(written["credentialNotice"] as? String).hasPrefix("Certyfikat KSeF wygasł "))
        XCTAssertEqual(written["credentialExpired"] as? Bool, true)
    }

    func testASetupFailureDropsTheNoticeOfAReplacedCertificate() async throws {
        let url = try temporaryDirectory().appendingPathComponent("widget.json")
        try previousSnapshotWithAStaleNotice(at: url, expired: true)

        await reportSetupFailure(
            setupMessage, snapshotURL: url, certificateURL: files.certificateURL, now: START, notify: { _, _ in }, log: { _ in }
        )

        let written = try jsonObject(url)
        XCTAssertNil(written["credentialNotice"])
        XCTAssertNil(written["credentialExpired"])
    }

    func testASetupFailureWritesNoNoticeForAnUnreadableOrMissingCertificate() async throws {
        let folder = try temporaryDirectory()
        let garbage = folder.appendingPathComponent("garbage.crt")
        try Data("not a certificate".utf8).write(to: garbage)
        for certificateURL in [garbage, folder.appendingPathComponent("missing.crt"), nil] {
            let url = folder.appendingPathComponent("widget-\(UUID().uuidString).json")
            try previousSnapshotWithAStaleNotice(at: url, expired: true)

            await reportSetupFailure(
                setupMessage, snapshotURL: url, certificateURL: certificateURL, now: START, notify: { _, _ in }, log: { _ in }
            )

            let written = try jsonObject(url)
            XCTAssertNil(written["credentialNotice"], certificateURL?.lastPathComponent ?? "nil")
            XCTAssertNil(written["credentialExpired"], certificateURL?.lastPathComponent ?? "nil")
        }
    }

    func testARepeatedSetupFailureStaysQuietAndKeepsTheRows() async throws {
        let url = try temporaryDirectory().appendingPathComponent("widget.json")
        try previousSnapshot(at: url)
        let notifications = Locked(0)

        for _ in 0..<2 {
            await reportSetupFailure(setupMessage, snapshotURL: url, certificateURL: nil, now: START, notify: { _, _ in notifications.update { $0 += 1 } }, log: { _ in })
        }

        XCTAssertEqual(notifications.value, 1)
        XCTAssertEqual(try SnapshotFile.decode(Data(contentsOf: url)).invoices.map(\.ksefNumber), ["K2", "K1"])
        XCTAssertNotNil(try jsonObject(url)["yearSummary"])
    }

    private func markURL() -> URL { root.appendingPathComponent("announced-\(UUID().uuidString).json") }

    /// A folder as an earlier run left it: identity, checkpoint, the saved invoices, and optionally a mark.
    private func prepare(_ r: Rig, saved: [Int], markLines: Int?, markDir: String? = nil) throws {
        try writeDataFolderMarker(r.dataDir, settings: r.options.settings)
        let store = try Store.open(dataDir: r.dataDir, now: r.options.now)
        try store.writeCheckpoint(HWM)
        for n in saved {
            let invoice = fakeInvoice(n)
            try store.saveInvoice(invoice.metadata, xml: invoice.xml)
        }
        if let markLines {
            try writeAnnounceMark(
                AnnounceMark(dataDir: markDir ?? r.dataDir.path, indexLines: markLines), to: try XCTUnwrap(r.options.announceMarkURL)
            )
        }
    }

    private func mark(_ r: Rig) -> AnnounceMark? { r.options.announceMarkURL.flatMap(readAnnounceMark) }

    func testInvoicesSavedButNotAnnouncedAreAnnouncedByTheNextRun() async throws {
        let r = rig(announceMarkURL: markURL())
        try prepare(r, saved: [1, 2], markLines: 1)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(r.notifications.value[0].title, "KSeF: 1 nowa faktura")
        XCTAssertEqual(r.notifications.value[0].message, "Sprzedawca 2: 200,50 PLN")
        let report = try text(reportURL(r.dataDir))
        XCTAssertTrue(report.contains("FV/2") && !report.contains("FV/1"))
        XCTAssertEqual(mark(r)?.indexLines, 2)

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.notifications.value.count, 1)
    }

    func testAFirstRunWithoutAMarkAnnouncesNothingOld() async throws {
        let r = rig(announceMarkURL: markURL())
        try prepare(r, saved: [1, 2, 3], markLines: nil)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(r.notifications.value.count, 0)
        XCTAssertFalse(exists(reportURL(r.dataDir)))
        XCTAssertTrue(r.logs.value.contains("announce mark reset to 3"))
        XCTAssertEqual(mark(r), AnnounceMark(dataDir: r.dataDir.path, indexLines: 3))
    }

    func testTheBaselineMarkIsWrittenBeforeTheDownloadSoACrashStillAnnouncesWhatWasSaved() async throws {
        let url = markURL()
        let atDownload = Locked<Data?>(nil)
        let r = rig(
            invoices: [fakeInvoice(4)],
            downloadStatus: { _ in
                atDownload.value = try? Data(contentsOf: url)
                return nil
            },
            announceMarkURL: url
        )
        try prepare(r, saved: [1, 2, 3], markLines: nil)

        _ = await KsefCore.run(r.options)

        let markAtDownload = try XCTUnwrap(atDownload.value)
        XCTAssertEqual(try JSONDecoder().decode(AnnounceMark.self, from: markAtDownload), AnnounceMark(dataDir: r.dataDir.path, indexLines: 3))
        XCTAssertEqual(r.notifications.value.count, 1)

        // The process dies before the end-of-run mark write: the mark is what the download left behind.
        try markAtDownload.write(to: url)
        _ = await KsefCore.run(r.options)

        XCTAssertEqual(r.notifications.value.map(\.message), ["Sprzedawca 4: 400,50 PLN", "Sprzedawca 4: 400,50 PLN"])
        XCTAssertEqual(mark(r)?.indexLines, 4)
    }

    func testAMarkForAnotherFolderOrBeyondTheIndexIsABaseline() async throws {
        let elsewhere = rig(announceMarkURL: markURL())
        try prepare(elsewhere, saved: [1, 2], markLines: 0, markDir: "/elsewhere")

        _ = await KsefCore.run(elsewhere.options)

        XCTAssertEqual(elsewhere.notifications.value.count, 0)
        XCTAssertEqual(mark(elsewhere), AnnounceMark(dataDir: elsewhere.dataDir.path, indexLines: 2))

        let beyond = rig(announceMarkURL: markURL())
        try prepare(beyond, saved: [1, 2], markLines: 9)

        _ = await KsefCore.run(beyond.options)

        XCTAssertEqual(beyond.notifications.value.count, 0)
        XCTAssertEqual(mark(beyond)?.indexLines, 2)
    }

    func testNewAndUnannouncedInvoicesAreAnnouncedTogether() async throws {
        let r = rig(invoices: [fakeInvoice(3)], announceMarkURL: markURL())
        try prepare(r, saved: [1, 2], markLines: 1)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.saved.count, 2)
        XCTAssertEqual(r.notifications.value.map(\.title), ["KSeF: 2 nowe faktury"])
        XCTAssertEqual(r.notifications.value[0].message, "Sprzedawca 2: 200,50 PLN; Sprzedawca 3: 300,50 PLN")
        XCTAssertEqual(mark(r)?.indexLines, 3)
    }

    func testAFailedRunStillAnnouncesWhatWasSavedBefore() async throws {
        let r = rig(
            authStatus: FakeAuthStatus(code: 460, description: "Błąd certyfikatu"), announceMarkURL: markURL()
        )
        try prepare(r, saved: [1, 2], markLines: 1)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(r.notifications.value[0].title, "KSeF: błąd pobierania faktur")
        XCTAssertTrue(r.notifications.value[0].message.hasSuffix(" Zapisano wcześniej: 1."))
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains("FV/2"))
        XCTAssertEqual(mark(r)?.indexLines, 2)
    }

    func testAFailedRewindStillAnnouncesInvoicesSavedEarlier() async throws {
        let r = rig(announceMarkURL: markURL())
        try prepare(r, saved: [1, 2, 3, 4, 5], markLines: 3)
        // The state says nine entries, the index holds five: a shrink is detected, and the immutable file makes the rewind's write fail.
        let statePath = r.dataDir.appendingPathComponent("state.json")
        try Data("{\"checkpoint\":\"2026-11-20T09:06:00.1234567+00:00\",\"indexEntries\":9}\n".utf8).write(to: statePath)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: statePath.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: statePath.path) }

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(summary.saved.map(\.invoiceNumber), ["FV/4", "FV/5"])
        XCTAssertEqual(r.notifications.value.map(\.title), ["KSeF: błąd pobierania faktur"])
        XCTAssertTrue(r.notifications.value[0].message.hasSuffix(" Zapisano wcześniej: 2."), r.notifications.value[0].message)
        let report = try text(reportURL(r.dataDir))
        XCTAssertTrue(report.contains("FV/4") && report.contains("FV/5") && !report.contains("FV/3"))
        XCTAssertEqual(mark(r)?.indexLines, 5)
        let requests = await r.fake.requests.count
        XCTAssertEqual(requests, 0)
    }

    func testUnannouncedInvoicesAreAnnouncedWhenTheKeyPasswordIsWrong() async throws {
        let r = rig(keyPassword: "wrong", announceMarkURL: markURL())
        try prepare(r, saved: [1, 2], markLines: 1)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertTrue(summary.reason?.hasPrefix("Nie można odczytać klucza prywatnego") ?? false)
        XCTAssertEqual(summary.saved.map(\.invoiceNumber), ["FV/2"])
        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertTrue(r.notifications.value[0].message.hasSuffix(" Zapisano wcześniej: 1."))
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains("FV/2"))
        XCTAssertEqual(mark(r)?.indexLines, 2)
        let requests = await r.fake.requests.count
        XCTAssertEqual(requests, 0)
    }

    private func writeIndex(_ r: Rig, _ numbers: [Int], tail: String = "") throws {
        let lines = try indexLines(r.dataDir)
        let byInvoice = Dictionary(uniqueKeysWithValues: zip([1, 2, 3, 4], lines))
        try Data((numbers.map { byInvoice[$0]! + "\n" }.joined() + tail).utf8).write(to: r.dataDir.appendingPathComponent("index.jsonl"))
    }

    func testAMarkCountsRawLinesSoADuplicateDoesNotHideANewInvoice() async throws {
        let r = rig(announceMarkURL: markURL())
        try prepare(r, saved: [1, 2, 3], markLines: nil)
        try writeIndex(r, [1, 1, 2, 3])
        try writeAnnounceMark(AnnounceMark(dataDir: r.dataDir.path, indexLines: 3), to: try XCTUnwrap(r.options.announceMarkURL))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.saved.map(\.invoiceNumber), ["FV/3"])
        XCTAssertEqual(r.notifications.value.map(\.message), ["Sprzedawca 3: 300,50 PLN"])
        XCTAssertEqual(mark(r)?.indexLines, 4)
    }

    func testADuplicateAndANewLineAfterTheMarkAnnounceOnlyTheNewOne() async throws {
        let r = rig(announceMarkURL: markURL())
        try prepare(r, saved: [1, 2, 3], markLines: nil)
        try writeIndex(r, [1, 2, 1, 3])
        try writeAnnounceMark(AnnounceMark(dataDir: r.dataDir.path, indexLines: 2), to: try XCTUnwrap(r.options.announceMarkURL))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.saved.map(\.invoiceNumber), ["FV/3"])
        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(mark(r)?.indexLines, 4)
    }

    func testATornTailAfterTheMarkAnnouncesNothingAndKeepsTheMark() async throws {
        let r = rig(announceMarkURL: markURL())
        try prepare(r, saved: [1, 2], markLines: 2)
        try writeIndex(r, [1, 2], tail: "{\"ksefNumber\":")

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(r.notifications.value.count, 0)
        XCTAssertEqual(try indexLines(r.dataDir).count, 2)
        XCTAssertTrue(try text(r.dataDir.appendingPathComponent("index.jsonl")).hasSuffix("\n"))
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains("Usunięto uszkodzoną ostatnią linię pliku index.jsonl."))
        XCTAssertEqual(mark(r)?.indexLines, 2)
    }

    func testATornIndexLineIsNotedInTheReport() async throws {
        let r = rig()
        try prepare(r, saved: [1, 2], markLines: nil)
        try writeIndex(r, [1, 2], tail: "{\"ksefNumber\":")

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertEqual(r.notifications.value.count, 0)
        let report = try text(reportURL(r.dataDir))
        XCTAssertTrue(report.contains("Status: zakończone"))
        XCTAssertTrue(report.contains("Usunięto uszkodzoną ostatnią linię pliku index.jsonl."))
        XCTAssertTrue(r.logs.value.contains("dropped a torn last line of index.jsonl"))

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(try text(reportURL(r.dataDir)).components(separatedBy: "Usunięto uszkodzoną").count, 2)
    }

    func testAQuitBeforeAnythingWasSavedStillReportsATornLineButStaysQuiet() async throws {
        let quit = Locked(true)
        let r = rig(invoices: [fakeInvoice(1)], stopRequested: { quit.value })
        try prepare(r, saved: [], markLines: nil)
        try Data("{\"ksefNumber\":".utf8).write(to: r.dataDir.appendingPathComponent("index.jsonl"))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .partial)
        XCTAssertEqual(r.notifications.value.count, 0)
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains("Usunięto uszkodzoną ostatnią linię pliku index.jsonl."))
    }

    func testARefusedFolderKeepsItsTornIndexLine() async throws {
        let r = rig(invoices: [fakeInvoice(1)])
        try writeIdentity(r.dataDir, nip: "1111111111", environment: "test")
        let index = r.dataDir.appendingPathComponent("index.jsonl")
        let torn = Data("{\"ksefNumber\":".utf8)
        try torn.write(to: index)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(try Data(contentsOf: index), torn)
    }

    func testATornLedgerLineIsNotedInTheReportToo() async throws {
        let r = rig(invoices: [fakeInvoice(1)])
        _ = await KsefCore.run(r.options)
        let ledger = r.dataDir.appendingPathComponent("ledger.jsonl")
        let intact = try text(ledger)
        try append(Data("{\"ksefNumber\":".utf8), to: ledger)

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(try text(ledger), intact)
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains("Usunięto uszkodzoną ostatnią linię pliku ledger.jsonl."))
        XCTAssertTrue(r.logs.value.contains("dropped a torn last line of ledger.jsonl"))
        XCTAssertEqual(r.notifications.value.count, 1)
    }

    func testAMarkThatCannotBeWrittenIsLoggedAndTheRunCompletes() async throws {
        let blocker = root.appendingPathComponent("file-not-dir")
        try Data().write(to: blocker)
        let r = rig(invoices: [fakeInvoice(1)], announceMarkURL: blocker.appendingPathComponent("announced.json"))

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        XCTAssertTrue(r.logs.value.contains { $0.hasPrefix("could not save the announce mark:") })
    }

    func testADryRunNeverTouchesTheMark() async throws {
        let r = rig(dryRun: true, announceMarkURL: markURL())
        try prepare(r, saved: [1], markLines: 0)
        let before = try Data(contentsOf: try XCTUnwrap(r.options.announceMarkURL))

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(r.options.announceMarkURL)), before)
        XCTAssertEqual(r.notifications.value.count, 0)
        XCTAssertEqual(r.logs.value.count, 1)
    }

    func testTheMarkStaysWhenNothingCouldBeAnnounced() async throws {
        let r = rig(notify: { _, _ in throw KsefError("Powiadomienia są wyłączone") }, announceMarkURL: markURL())
        try prepare(r, saved: [1, 2], markLines: 1)
        try Data().write(to: r.dataDir.appendingPathComponent("reports"))

        _ = await KsefCore.run(r.options)

        XCTAssertEqual(mark(r)?.indexLines, 1)

        try FileManager.default.removeItem(at: r.dataDir.appendingPathComponent("reports"))
        let notifications = r.notifications
        var working = r.options
        working.notify = { title, message in notifications.update { $0.append((title, message)) } }
        _ = await KsefCore.run(working)

        XCTAssertEqual(r.notifications.value.map(\.message), ["Sprzedawca 2: 200,50 PLN"])
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains("FV/2"))
        XCTAssertEqual(mark(r)?.indexLines, 2)
    }

    // The same scenario as testTheMarkStaysWhenNothingCouldBeAnnounced, once with a throwing `notify` and once with a throwing
    // `notifyInvoices`: nothing may differ.
    func testAThrowingInvoiceNotificationLeavesTheMarkLikeAThrowingNotification() async throws {
        struct Outcome: Equatable {
            var status: RunStatus
            var markAfterFailure: Int?
            var markAfterRetry: Int?
            var announcedMessages: [String]
            var report: String
        }
        func scenario(throwingInvoiceNotification: Bool) async throws -> Outcome {
            let failing: @Sendable (String, String) async throws -> Void = { _, _ in throw KsefError("Powiadomienia są wyłączone") }
            let r = rig(notify: throwingInvoiceNotification ? nil : failing, announceMarkURL: markURL())
            try prepare(r, saved: [1, 2], markLines: 1)
            try Data().write(to: r.dataDir.appendingPathComponent("reports"))
            var broken = r.options
            if throwingInvoiceNotification { broken.notifyInvoices = { _, _, _ in throw KsefError("Powiadomienia są wyłączone") } }
            let summary = await KsefCore.run(broken)
            let afterFailure = mark(r)?.indexLines

            try FileManager.default.removeItem(at: r.dataDir.appendingPathComponent("reports"))
            let messages = Locked<[String]>([])
            var working = broken
            working.notify = { _, message in messages.update { $0.append(message) } }
            if throwingInvoiceNotification {
                working.notifyInvoices = { @Sendable _, message, _ in messages.update { $0.append(message) } }
            } else {
                working.notifyInvoices = nil
            }
            _ = await KsefCore.run(working)
            return Outcome(
                status: summary.status, markAfterFailure: afterFailure, markAfterRetry: mark(r)?.indexLines,
                announcedMessages: messages.value, report: try text(reportURL(r.dataDir))
            )
        }

        let plain = try await scenario(throwingInvoiceNotification: false)
        let invoices = try await scenario(throwingInvoiceNotification: true)

        XCTAssertEqual(plain.markAfterFailure, 1)
        XCTAssertEqual(plain.markAfterRetry, 2)
        XCTAssertEqual(plain.announcedMessages, ["Sprzedawca 2: 200,50 PLN"])
        XCTAssertEqual(invoices, plain)
    }

    func testAQuitDuringARunAnnouncesWhatWasSaved() async throws {
        let quit = Locked(false)
        let first = fakeInvoice(1).metadata.ksefNumber
        let r = rig(
            invoices: [fakeInvoice(1), fakeInvoice(2), fakeInvoice(3)],
            downloadStatus: { number in
                if number == first { quit.value = true }
                return nil
            },
            announceMarkURL: markURL(), stopRequested: { quit.value }
        )
        try prepare(r, saved: [], markLines: 0)

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .partial)
        XCTAssertEqual(summary.saved.count, 1)
        XCTAssertEqual(r.notifications.value.count, 1)
        XCTAssertEqual(r.notifications.value[0].title, "KSeF: pobrano częściowo (1)")
        XCTAssertEqual(r.notifications.value[0].message, "Pobieranie przerwane przy zamykaniu aplikacji. Reszta przy następnym uruchomieniu.")
        XCTAssertTrue(try text(reportURL(r.dataDir)).contains("Status: częściowe — Pobieranie przerwane przy zamykaniu aplikacji."))
        let queries = await metadataQueries(r)
        XCTAssertEqual(queries, 1)
        XCTAssertEqual(mark(r)?.indexLines, 1)
        XCTAssertFalse(exists(r.snapshotURL))

        quit.value = false
        let again = await KsefCore.run(r.options)

        XCTAssertEqual(again.status, .complete)
        XCTAssertEqual(again.saved.count, 2)
        XCTAssertEqual(mark(r)?.indexLines, 3)
    }

    func testAQuitBeforeAnythingWasSavedStaysQuiet() async throws {
        let quit = Locked(false)
        let r = rig(invoices: [fakeInvoice(1)], stopRequested: { quit.value })
        _ = await KsefCore.run(sharing(r.snapshotURL, rig()))
        let snapshotBefore = try Data(contentsOf: r.snapshotURL)
        quit.value = true

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .partial)
        XCTAssertEqual(summary.saved.count, 0)
        XCTAssertEqual(r.notifications.value.count, 0)
        XCTAssertFalse(exists(reportURL(r.dataDir)))
        XCTAssertEqual(try Data(contentsOf: r.snapshotURL), snapshotBefore)
    }

    func testAQuitStopsTheLedgerBeforeItsNextQuery() async throws {
        let quit = Locked(false)
        let r = rig(
            invoices: [fakeInvoice(1)], notify: { _, _ in quit.value = true }, stopRequested: { quit.value }
        )

        let summary = await KsefCore.run(r.options)

        XCTAssertEqual(summary.status, .complete)
        let queries = await metadataQueries(r)
        XCTAssertEqual(queries, 1)
        XCTAssertTrue(r.logs.value.contains("ledger stopped: quit"))
        XCTAssertNil(summary.ledgerProblem, "a quit is no problem")
    }
}
