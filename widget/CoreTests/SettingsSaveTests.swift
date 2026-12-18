import XCTest
@testable import KsefCore

private struct FailingSecretStore: SecretStore {
    func readKeyPassword() throws -> String { throw KsefError("unused") }
    func saveKeyPassword(_ password: String) throws { throw KsefError("Pęk kluczy: odmowa (OSStatus -1)") }
}

final class SettingsSaveTests: XCTestCase {
    private let today = instant("2026-11-26T12:00:00Z")
    private let missingInputs = "Wybierz certyfikat i klucz oraz wpisz hasło klucza."
    private var paths: AppPaths!
    private var files: TestCredentialFiles!
    private var source: URL!
    private var dataDir: String!

    override func setUpWithError() throws {
        let root = try temporaryDirectory()
        paths = AppPaths(home: root.appendingPathComponent("home"))
        source = root.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        files = try TestCredentials.make(nip: randomNip(), keyType: .rsa, in: source)
        dataDir = root.appendingPathComponent("invoices").path
    }

    private func draft(
        nip: String = "5265877635", environment: KsefEnvironment = .prod, startDate: String = "2026-02-01",
        withFiles: Bool = true, password: String? = nil, using credentials: TestCredentialFiles? = nil,
        vatPeriod: VatPeriod = .monthly, ryczaltRate: String = "", visibleInvoices: Int? = nil
    ) -> SettingsDraft {
        let credentials = credentials ?? files!
        return SettingsDraft(
            nip: nip, environment: environment, startDate: startDate, dataDir: dataDir,
            certificate: withFiles ? credentials.certificateURL : nil, key: withFiles ? credentials.keyURL : nil,
            password: password ?? (withFiles ? credentials.password : ""), vatPeriod: vatPeriod, ryczaltRate: ryczaltRate,
            visibleInvoices: visibleInvoices
        )
    }

    private func appFolderContents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: paths.appFolder.path).sorted()
    }

    /// A first save followed by a successful check, as the owner's installation looks before a renewal.
    private func installedAndVerified(secrets: SecretStore) throws -> Settings {
        var verified = try save(draft(), secrets: secrets)
        verified.verified = true
        try SettingsFile.save(verified, to: paths.settings)
        return verified
    }

    private func save(
        _ draft: SettingsDraft, previous: Settings? = nil, secrets: SecretStore = FakeSecretStore()
    ) throws -> Settings {
        try saveSettings(draft, previous: previous, paths: paths, secrets: secrets, today: today)
    }

    private func message(_ body: () throws -> Void) -> String? {
        do {
            try body()
            return nil
        } catch {
            return errorMessage(error)
        }
    }

    func testSavesAnUnverifiedSettingsAfterInstallingTheCredentials() throws {
        let secrets = FakeSecretStore()

        let saved = try save(draft(), secrets: secrets)

        XCTAssertEqual(
            saved, Settings(nip: "5265877635", environment: .prod, startDate: "2026-02-01", dataDir: dataDir, verified: false, vatPeriod: .monthly)
        )
        XCTAssertEqual(try SettingsFile.load(paths.settings), saved)
        XCTAssertEqual(secrets.saved, [files.password])
        XCTAssertTrue(exists(paths.certificate) && exists(paths.key))
        XCTAssertTrue(exists(URL(fileURLWithPath: dataDir)))
    }

    func testKeychainFailureOnAFirstInstallLeavesAnUnverifiedSettingsAndNoCredentials() throws {
        let text = message { _ = try save(draft(), secrets: FailingSecretStore()) }

        XCTAssertEqual(text, "Pęk kluczy: odmowa (OSStatus -1)")
        XCTAssertEqual(try SettingsFile.load(paths.settings)?.verified, false)
        XCTAssertEqual(try appFolderContents(), ["settings.json"])
    }

    func testAFailedKeychainWriteOnARenewalKeepsTheOldFilesAndResetsVerified() throws {
        let secrets = FakeSecretStore()
        let verified = try installedAndVerified(secrets: secrets)
        let oldCertificate = try Data(contentsOf: paths.certificate)
        let oldKey = try Data(contentsOf: paths.key)
        let next = try TestCredentials.make(nip: randomNip(), keyType: .ec, in: source)

        let text = message { _ = try save(draft(using: next), previous: verified, secrets: FailingSecretStore()) }

        XCTAssertEqual(text, "Pęk kluczy: odmowa (OSStatus -1)")
        XCTAssertEqual(try Data(contentsOf: paths.certificate), oldCertificate)
        XCTAssertEqual(try Data(contentsOf: paths.key), oldKey)
        XCTAssertEqual(try SettingsFile.load(paths.settings)?.verified, false)
        XCTAssertEqual(secrets.saved, [files.password])
        XCTAssertEqual(try appFolderContents(), ["ksef-auth.crt", "ksef-auth.key", "settings.json"])
    }

    func testAFailedStagingChangesNothing() throws {
        let secrets = FakeSecretStore()
        let verified = try installedAndVerified(secrets: secrets)
        let oldCertificate = try Data(contentsOf: paths.certificate)
        let oldKey = try Data(contentsOf: paths.key)
        let settingsBefore = try Data(contentsOf: paths.settings)
        let blocker = paths.appFolder.appendingPathComponent("ksef-auth.key.new")
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: false)
        let next = try TestCredentials.make(nip: randomNip(), keyType: .ec, in: source)

        XCTAssertNotNil(message { _ = try save(draft(using: next), previous: verified, secrets: secrets) })

        XCTAssertEqual(try Data(contentsOf: paths.certificate), oldCertificate)
        XCTAssertEqual(try Data(contentsOf: paths.key), oldKey)
        XCTAssertEqual(try Data(contentsOf: paths.settings), settingsBefore)
        XCTAssertEqual(secrets.saved, [files.password])
        XCTAssertEqual(try appFolderContents(), ["ksef-auth.crt", "ksef-auth.key", "ksef-auth.key.new", "settings.json"])
    }

    func testARenewalReplacesBothFilesAndThePasswordAndResetsVerified() throws {
        let secrets = FakeSecretStore()
        let verified = try installedAndVerified(secrets: secrets)
        let next = try TestCredentials.make(nip: randomNip(), keyType: .ec, in: source)

        let saved = try save(draft(using: next), previous: verified, secrets: secrets)

        XCTAssertFalse(saved.verified)
        XCTAssertEqual(try SettingsFile.load(paths.settings)?.verified, false)
        XCTAssertEqual(try Data(contentsOf: paths.certificate), try Data(contentsOf: next.certificateURL))
        XCTAssertEqual(try Data(contentsOf: paths.key), try Data(contentsOf: next.keyURL))
        XCTAssertEqual(secrets.saved, [files.password, next.password])
        XCTAssertEqual(try appFolderContents(), ["ksef-auth.crt", "ksef-auth.key", "settings.json"])
    }

    func testWrongPasswordWritesNothing() {
        let text = message { _ = try save(draft(password: "wrong")) }

        XCTAssertTrue(try XCTUnwrap(text).hasPrefix("Nie można odczytać klucza prywatnego (złe hasło lub format)"))
        XCTAssertFalse(exists(paths.appFolder))
    }

    func testInvalidFieldsAreRejectedBeforeAnythingIsInstalled() {
        XCTAssertEqual(
            message { _ = try save(draft(nip: "5265877636")) }, "NIP musi mieć 10 cyfr i poprawną sumę kontrolną"
        )
        XCTAssertEqual(
            message { _ = try save(draft(startDate: "2026-11-27")) },
            "Data początkowa musi mieć format RRRR-MM-DD i nie może być z przyszłości"
        )
        XCTAssertFalse(exists(paths.appFolder))
    }

    func testPartialCredentialInputIsRejected() {
        var certificateOnly = draft(withFiles: false)
        certificateOnly.certificate = files.certificateURL
        XCTAssertEqual(message { _ = try save(certificateOnly) }, missingInputs)
        XCTAssertEqual(message { _ = try save(draft(withFiles: false, password: "x")) }, missingInputs)
        XCTAssertFalse(exists(paths.appFolder))
    }

    func testStoredCredentialsAreRequiredWhenNothingIsEntered() {
        XCTAssertEqual(message { _ = try save(draft(withFiles: false)) }, missingInputs)
    }

    func testKeepsStoredCredentialsAndVerifiedWhenIdentityIsUnchanged() throws {
        let secrets = FakeSecretStore()
        let first = try save(draft(), secrets: secrets)
        var verified = first
        verified.verified = true

        let second = try save(draft(startDate: "2026-03-01", withFiles: false), previous: verified, secrets: secrets)

        XCTAssertTrue(second.verified)
        XCTAssertEqual(second.startDate, "2026-03-01")
        XCTAssertEqual(secrets.saved.count, 1)
    }

    func testSaveStartsFromThePreviousSettings() throws {
        let secrets = FakeSecretStore()
        var previous = try save(draft(), secrets: secrets)
        previous.verified = true

        let saved = try save(draft(startDate: "2026-03-01", withFiles: false), previous: previous, secrets: secrets)

        var expected = previous
        expected.startDate = "2026-03-01"
        XCTAssertEqual(saved, expected)
        XCTAssertTrue(saved.verified)
        XCTAssertEqual(try SettingsFile.load(paths.settings), expected)
    }

    func testCarriesTheEstimateSettingsAndKeepsVerified() throws {
        let secrets = FakeSecretStore()
        var verified = try save(draft(), secrets: secrets)
        verified.verified = true
        try SettingsFile.save(verified, to: paths.settings)

        let saved = try save(draft(withFiles: false, vatPeriod: .quarterly, ryczaltRate: "8,5"), previous: verified, secrets: secrets)

        XCTAssertTrue(saved.verified)
        XCTAssertEqual(saved.vatPeriod, .quarterly)
        XCTAssertEqual(saved.ryczaltRatePermille, 85)
        XCTAssertEqual(try SettingsFile.load(paths.settings), saved)

        let before = try Data(contentsOf: paths.settings)
        XCTAssertNotNil(message { _ = try save(draft(withFiles: false, ryczaltRate: "abc"), previous: saved, secrets: secrets) })
        XCTAssertEqual(try Data(contentsOf: paths.settings), before)
    }

    func testCarriesTheInvoiceCountAndKeepsVerified() throws {
        let secrets = FakeSecretStore()
        var verified = try save(draft(), secrets: secrets)
        verified.verified = true
        try SettingsFile.save(verified, to: paths.settings)

        let saved = try save(draft(withFiles: false, visibleInvoices: 15), previous: verified, secrets: secrets)

        XCTAssertEqual(saved.visibleInvoices, 15)
        XCTAssertTrue(saved.verified)
        XCTAssertEqual(try SettingsFile.load(paths.settings), saved)
    }

    func testADraftWithoutACountKeepsThePreviousOne() throws {
        let secrets = FakeSecretStore()
        var previous = try save(draft(), secrets: secrets)
        previous.visibleInvoices = 12

        let saved = try save(draft(withFiles: false), previous: previous, secrets: secrets)

        XCTAssertEqual(saved.visibleInvoices, 12)
    }

    func testAnOutOfRangeCountIsClamped() throws {
        let secrets = FakeSecretStore()
        let previous = try save(draft(), secrets: secrets)

        XCTAssertEqual(try save(draft(withFiles: false, visibleInvoices: 101), previous: previous, secrets: secrets).visibleInvoices, 100)
        XCTAssertEqual(try save(draft(withFiles: false, visibleInvoices: 99), previous: previous, secrets: secrets).visibleInvoices, 99)
        XCTAssertEqual(try save(draft(withFiles: false, visibleInvoices: 0), previous: previous, secrets: secrets).visibleInvoices, 1)
    }

    func testSnapshotRowsNeedRewrite() {
        func settings(
            _ count: Int?, nip: String = "5265877635", environment: KsefEnvironment = .prod, dataDir: String = "/tmp/a", verified: Bool = true
        ) -> Settings {
            Settings(nip: nip, environment: environment, startDate: "2026-02-01", dataDir: dataDir, verified: verified, visibleInvoices: count)
        }

        XCTAssertTrue(snapshotRowsNeedRewrite(previous: settings(8), saved: settings(12)))
        XCTAssertTrue(snapshotRowsNeedRewrite(previous: settings(20), saved: settings(100)))
        XCTAssertTrue(snapshotRowsNeedRewrite(previous: settings(nil), saved: settings(3)))
        XCTAssertTrue(snapshotRowsNeedRewrite(previous: settings(12), saved: settings(nil)))
        XCTAssertFalse(snapshotRowsNeedRewrite(previous: nil, saved: settings(12)))
        XCTAssertFalse(snapshotRowsNeedRewrite(previous: settings(nil), saved: settings(8)))
        XCTAssertFalse(snapshotRowsNeedRewrite(previous: settings(200), saved: settings(100)))
        XCTAssertFalse(snapshotRowsNeedRewrite(previous: settings(8), saved: settings(12, nip: "1234563218")))
        XCTAssertFalse(snapshotRowsNeedRewrite(previous: settings(8), saved: settings(12, environment: .test)))
        XCTAssertFalse(snapshotRowsNeedRewrite(previous: settings(8), saved: settings(12, dataDir: "/tmp/b")))
        XCTAssertFalse(snapshotRowsNeedRewrite(previous: settings(8, verified: false), saved: settings(12, verified: false)))
        XCTAssertFalse(snapshotRowsNeedRewrite(previous: settings(8), saved: settings(12, verified: false)))
    }

    func testChangingNipEnvironmentOrCredentialsResetsVerified() throws {
        let secrets = FakeSecretStore()
        var verified = try save(draft(), secrets: secrets)
        verified.verified = true

        XCTAssertFalse(try save(draft(nip: "1234563218", withFiles: false), previous: verified, secrets: secrets).verified)
        XCTAssertFalse(try save(draft(environment: .test, withFiles: false), previous: verified, secrets: secrets).verified)
        XCTAssertFalse(try save(draft(), previous: verified, secrets: secrets).verified)
    }

    func testStartDateTextIsTheWarsawCalendarDay() throws {
        XCTAssertEqual(startDateText(instant("2026-11-25T23:30:00Z")), "2026-11-26")
        XCTAssertEqual(startDateText(instant("2026-07-01T21:59:00Z")), "2026-07-01")
        XCTAssertEqual(startDateText(instant("2026-07-01T22:00:00Z")), "2026-07-02")
        for text in ["2026-11-26", "2026-07-01", "2026-03-29"] {
            XCTAssertEqual(startDateText(try XCTUnwrap(startDate(fromText: text))), text)
        }
        XCTAssertNil(startDate(fromText: "garbage"))
    }

    func testDefaultStartDateIsTheUtcDayAndPassesValidation() throws {
        let justAfterWarsawMidnight = instant("2026-11-26T23:30:00Z")
        let text = defaultStartDateText(now: justAfterWarsawMidnight)

        XCTAssertEqual(text, "2026-11-26")
        let settings = Settings(nip: "5265877635", environment: .prod, startDate: text, dataDir: "/tmp/x", verified: false)
        XCTAssertNoThrow(try settings.validate(today: justAfterWarsawMidnight))
        XCTAssertEqual(startDateText(try XCTUnwrap(startDate(fromText: text))), text)
        XCTAssertEqual(defaultStartDateText(now: instant("2026-11-27T00:00:00Z")), "2026-11-27")
    }

    func testConnectionCheckTexts() {
        let counts = DryRunCounts(listed: 3, notSaved: 1)
        let ok = RunSummary(startedAt: today, status: .complete, reason: nil, failureKey: nil, saved: [], checked: counts)
        let failed = RunSummary(startedAt: today, status: .failed, reason: "Brak połączenia z KSeF: x", failureKey: "k", saved: [], checked: nil)

        XCTAssertEqual(connectionCheckResult(ok).text, "Połączenie działa. Faktury w pierwszym oknie: 3, jeszcze niezapisane: 1.")
        XCTAssertFalse(connectionCheckResult(ok).isError)
        XCTAssertEqual(connectionCheckResult(failed).text, "Błąd: Brak połączenia z KSeF: x")
        XCTAssertTrue(connectionCheckResult(failed).isError)
    }
}
