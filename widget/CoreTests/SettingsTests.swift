import XCTest
@testable import KsefCore

final class SettingsTests: XCTestCase {
    private let today = instant("2026-11-26T12:00:00Z")
    private let nipMessage = "NIP musi mieć 10 cyfr i poprawną sumę kontrolną"
    private let startDateMessage = "Data początkowa musi mieć format RRRR-MM-DD i nie może być z przyszłości"

    private func settings(
        nip: String = "5265877635", environment: KsefEnvironment = .prod, startDate: String = "2026-02-01",
        dataDir: String = "/tmp/x", verified: Bool = true, vatPeriod: VatPeriod? = nil
    ) -> Settings {
        Settings(nip: nip, environment: environment, startDate: startDate, dataDir: dataDir, verified: verified, vatPeriod: vatPeriod)
    }

    private func validationMessage(_ settings: Settings) -> String? {
        do {
            try settings.validate(today: today)
            return nil
        } catch {
            return errorMessage(error)
        }
    }

    func testAcceptsAValidSettings() {
        XCTAssertNil(validationMessage(settings()))
    }

    func testAcceptsAStartDateEqualToToday() {
        XCTAssertNil(validationMessage(settings(startDate: "2026-11-26")))
    }

    func testRejectsAnInvalidNipChecksum() {
        XCTAssertEqual(validationMessage(settings(nip: "5265877636")), nipMessage)
    }

    func testRejectsAStartDateWithAnImpossibleMonth() {
        XCTAssertEqual(validationMessage(settings(startDate: "2026-13-01")), startDateMessage)
    }

    func testRejectsAStartDateInTheWrongFormat() {
        XCTAssertEqual(validationMessage(settings(startDate: "1.02.2026")), startDateMessage)
    }

    func testRejectsAFutureStartDate() {
        XCTAssertEqual(validationMessage(settings(startDate: "2026-11-27")), startDateMessage)
    }

    func testRejectsADayThatDoesNotExist() {
        XCTAssertEqual(validationMessage(settings(startDate: "2026-02-30")), startDateMessage)
    }

    func testRejectsADateWrittenWithNonAsciiDigits() {
        XCTAssertEqual(validationMessage(settings(startDate: "２０２６-02-01")), startDateMessage)
    }

    func testRejectsARelativeDataDir() {
        XCTAssertEqual(validationMessage(settings(dataDir: "data")), "Folder faktur musi być ścieżką bezwzględną")
    }

    func testIsValidNip() {
        XCTAssertTrue(isValidNip("5265877635"))
        XCTAssertFalse(isValidNip("5265877636"))
        XCTAssertFalse(isValidNip("526587763"))
        XCTAssertFalse(isValidNip("0265877635"))
    }

    func testIsValidNipRejectsNonAsciiDigits() {
        XCTAssertFalse(isValidNip("５２６５８７７６３５"))
    }

    func testCorruptSettingsFiles() throws {
        let dir = try temporaryDirectory()
        let file = dir.appendingPathComponent("settings.json")
        let valid = #"{"nip":"5265877635","environment":"prod","startDate":"2026-02-01","dataDir":"/tmp/x","verified":true}"#
        let corrupt = [
            "null", #""x""#, "[]", "{", "",
            #"{"nip":5265877635,"environment":"prod","startDate":"2026-02-01","dataDir":"/tmp/x","verified":true}"#,
            #"{"nip":"5265877635","environment":"production","startDate":"2026-02-01","dataDir":"/tmp/x","verified":true}"#,
            #"{"nip":"5265877635","environment":"prod","startDate":"2026-02-01","dataDir":42,"verified":true}"#,
            valid.replacingOccurrences(of: "5265877635", with: "5265877636"),
        ]
        for text in corrupt {
            try text.write(to: file, atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try SettingsFile.load(file), text) {
                XCTAssertTrue(errorMessage($0).hasPrefix("Uszkodzony plik ustawień: "), "\(text) -> \(errorMessage($0))")
            }
        }
        try valid.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try SettingsFile.load(file), settings())
    }

    func testAValidShapeWithABadNipSaysWhy() throws {
        let file = try temporaryDirectory().appendingPathComponent("settings.json")
        try #"{"nip":"1","environment":"prod","startDate":"2026-02-01","dataDir":"/tmp/x","verified":true}"#
            .write(to: file, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try SettingsFile.load(file)) {
            XCTAssertEqual(errorMessage($0), "Uszkodzony plik ustawień: \(nipMessage)")
        }
    }

    private let rateMessage = "Stawka ryczałtu: wpisz liczbę od 0,1 do 100, np. 12 lub 8,5."

    func testTheFrozenSettingsShapeLoadsWithoutTheNewKeys() throws {
        let file = try temporaryDirectory().appendingPathComponent("settings.json")
        try ShapesFixture.load().settings.write(to: file, atomically: true, encoding: .utf8)

        let loaded = try XCTUnwrap(SettingsFile.load(file))

        XCTAssertNil(loaded.vatPeriod)
        XCTAssertNil(loaded.ryczaltRatePermille)
        XCTAssertNil(loaded.visibleInvoices)
        XCTAssertEqual(loaded.visibleInvoiceCount, 8)
        XCTAssertTrue(loaded.verified)
    }

    func testVisibleInvoicesIsClampedNeverRefused() throws {
        let file = try temporaryDirectory().appendingPathComponent("settings.json")
        let valid = #"{"nip":"5265877635","environment":"prod","startDate":"2026-02-01","dataDir":"/tmp/x","verified":true"#
        for (value, count) in [(0, 1), (101, 100), (-5, 1), (12, 12), (99, 99), (100, 100)] {
            try (valid + #","visibleInvoices":\#(value)}"#).write(to: file, atomically: true, encoding: .utf8)
            XCTAssertEqual(try SettingsFile.load(file)?.visibleInvoiceCount, count, "\(value)")
        }
        try (valid + #","visibleInvoices":"x"}"#).write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try SettingsFile.load(file)?.visibleInvoiceCount, 8)
    }

    func testAnyOtherVisibleInvoicesValueLoadsAsTheDefault() throws {
        let file = try temporaryDirectory().appendingPathComponent("settings.json")
        let valid = #"{"nip":"5265877635","environment":"prod","startDate":"2026-02-01","dataDir":"/tmp/x","verified":true"#
        for value in ["8.5", #""8""#, "1e30", "1e400", "-1e400", "true", "null", "[]", "{}", "9223372036854775808", "-9223372036854775809"] {
            try (valid + #","visibleInvoices":\#(value)}"#).write(to: file, atomically: true, encoding: .utf8)
            XCTAssertEqual(try SettingsFile.load(file)?.visibleInvoiceCount, 8, value)
        }
        for (value, count) in [("-1", 1), ("101", 100), ("9223372036854775807", 100), ("-9223372036854775808", 1)] {
            try (valid + #","visibleInvoices":\#(value)}"#).write(to: file, atomically: true, encoding: .utf8)
            XCTAssertEqual(try SettingsFile.load(file)?.visibleInvoiceCount, count, value)
        }
    }

    func testOtherKeysStayStrictAndTheLenientKeyDoesNotHideThem() throws {
        let file = try temporaryDirectory().appendingPathComponent("settings.json")
        let valid = #"{"nip":"5265877635","environment":"prod","startDate":"2026-02-01","dataDir":"/tmp/x","verified":true"#
        for extra in [
            #","vatPeriod":"yearly""#, #","vatPeriod":1"#, #","ryczaltRatePermille":"85""#, #","ryczaltRatePermille":8.5"#,
            #","visibleInvoices":"x","vatPeriod":"yearly""#,
        ] {
            try (valid + extra + "}").write(to: file, atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try SettingsFile.load(file), extra) {
                XCTAssertTrue(errorMessage($0).hasPrefix("Uszkodzony plik ustawień"), errorMessage($0))
            }
        }
        try #"{"nip":"5265877635","environment":"prod","startDate":"2026-02-01","dataDir":"/tmp/x","verified":"yes","visibleInvoices":3}"#
            .write(to: file, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try SettingsFile.load(file))
    }

    func testSavingWritesTheClampedCountNeverTheStoredValue() throws {
        let file = try temporaryDirectory().appendingPathComponent("settings.json")
        for (stored, written) in [(Int.max, 100), (Int.min, 1), (0, 1), (101, 100), (21, 21), (5, 5)] {
            var counting = settings()
            counting.visibleInvoices = stored
            try SettingsFile.save(counting, to: file)
            XCTAssertTrue(try text(file).hasSuffix("\"visibleInvoices\": \(written)\n}\n"), "\(stored)")
            XCTAssertEqual(try SettingsFile.load(file)?.visibleInvoiceCount, written)
        }
    }

    func testSavesVisibleInvoicesLastAndOnlyWhenSet() throws {
        let file = try temporaryDirectory().appendingPathComponent("settings.json")

        try SettingsFile.save(settings(), to: file)
        XCTAssertFalse(try text(file).contains("visibleInvoices"))
        XCTAssertTrue(try text(file).hasSuffix("\"verified\": true\n}\n"))

        var counting = settings(vatPeriod: .quarterly)
        counting.ryczaltRatePermille = 85
        counting.visibleInvoices = 12
        try SettingsFile.save(counting, to: file)

        XCTAssertTrue(try text(file).hasSuffix("\"ryczaltRatePermille\": 85,\n  \"visibleInvoices\": 12\n}\n"))
        XCTAssertEqual(try SettingsFile.load(file), counting)
    }

    func testSavesTheEstimateKeysOnlyWhenSet() throws {
        let file = try temporaryDirectory().appendingPathComponent("settings.json")

        try SettingsFile.save(settings(), to: file)
        let plain = try text(file)
        XCTAssertFalse(plain.contains("vatPeriod") || plain.contains("ryczaltRatePermille"))

        var estimating = settings()
        estimating.vatPeriod = .quarterly
        estimating.ryczaltRatePermille = 85
        try SettingsFile.save(estimating, to: file)

        XCTAssertTrue(try text(file).hasSuffix("\"verified\": true,\n  \"vatPeriod\": \"quarterly\",\n  \"ryczaltRatePermille\": 85\n}\n"))
        XCTAssertEqual(try SettingsFile.load(file), estimating)
        let monthly = settings(vatPeriod: .monthly)
        try SettingsFile.save(monthly, to: file)
        XCTAssertTrue(try text(file).hasSuffix("\"verified\": true,\n  \"vatPeriod\": \"monthly\"\n}\n"))
        XCTAssertEqual(try SettingsFile.load(file), monthly)
    }

    func testRejectsAnInvalidEstimateSetting() throws {
        let file = try temporaryDirectory().appendingPathComponent("settings.json")
        let valid = #"{"nip":"5265877635","environment":"prod","startDate":"2026-02-01","dataDir":"/tmp/x","verified":true"#
        for (extra, ending) in [(#","ryczaltRatePermille":0"#, rateMessage), (#","ryczaltRatePermille":1001"#, rateMessage), (#","vatPeriod":"yearly""#, nil)] {
            try (valid + extra + "}").write(to: file, atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try SettingsFile.load(file), extra) {
                let message = errorMessage($0)
                XCTAssertTrue(message.hasPrefix("Uszkodzony plik ustawień"), message)
                if let ending { XCTAssertTrue(message.hasSuffix(ending), message) }
            }
        }
        try (valid + #","ryczaltRatePermille":1000,"vatPeriod":"quarterly","futureKey":1}"#).write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try SettingsFile.load(file)?.ryczaltRatePermille, 1000)
    }

    func testParsesTheRateField() throws {
        for blank in ["", "  "] { XCTAssertNil(try ryczaltRatePermille(fromText: blank), blank) }
        let accepted: [(String, Int)] = [
            ("12", 120), ("8,5", 85), ("8.5", 85), ("12 %", 120), ("12%", 120), (" 0,1 ", 1), ("100", 1000), ("100,0", 1000),
        ]
        for (text, permille) in accepted { XCTAssertEqual(try ryczaltRatePermille(fromText: text), permille, text) }
        for text in ["0", "100,1", "8,55", "abc", "-5", "１２", "12,", "%", ",5", "1,2,3"] {
            XCTAssertThrowsError(try ryczaltRatePermille(fromText: text), text) { XCTAssertEqual(errorMessage($0), rateMessage) }
        }
        XCTAssertEqual([120, 85, 1].map(ryczaltRateText), ["12", "8,5", "0,1"])
    }

    func testMissingFileIsNil() throws {
        XCTAssertNil(try SettingsFile.load(try temporaryDirectory().appendingPathComponent("settings.json")))
    }

    func testSaveRoundTripsWithPermissions() throws {
        let folder = try temporaryDirectory().appendingPathComponent("app")
        let file = folder.appendingPathComponent("settings.json")
        let original = settings(environment: .test, verified: false)

        try SettingsFile.save(original, to: file)

        XCTAssertEqual(try SettingsFile.load(file), original)
        XCTAssertEqual(try permissions(file), 0o600)
        XCTAssertEqual(try permissions(folder), 0o700)
    }

    func testSaveReplacesAnExistingFile() throws {
        let file = try temporaryDirectory().appendingPathComponent("app/settings.json")
        try SettingsFile.save(settings(verified: false), to: file)
        try SettingsFile.save(settings(verified: true), to: file)
        XCTAssertEqual(try SettingsFile.load(file)?.verified, true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path), ["settings.json"])
    }

    func testMissingPasswordMessage() {
        XCTAssertEqual(
            KeychainSecretStore.missingPasswordMessage,
            "Brak hasła klucza w Pęku kluczy (usługa local.ksef-daily-fetch.KsefWidget, konto key-password)"
        )
    }

    func testAppPathsLiveUnderTheGivenHome() {
        let home = URL(fileURLWithPath: "/tmp/home")
        let paths = AppPaths(home: home)
        let appFolder = "/tmp/home/Library/Application Support/local.ksef-daily-fetch.KsefWidget"
        XCTAssertEqual(paths.appFolder.path, appFolder)
        XCTAssertEqual(paths.settings.path, "\(appFolder)/settings.json")
        XCTAssertEqual(paths.certificate.path, "\(appFolder)/ksef-auth.crt")
        XCTAssertEqual(paths.key.path, "\(appFolder)/ksef-auth.key")
        XCTAssertEqual(paths.announceMark.path, "\(appFolder)/announced.json")
        XCTAssertEqual(paths.credentialReminder.path, "\(appFolder)/credential-reminder.json")
        XCTAssertEqual(paths.estimateExclusions.path, "\(appFolder)/estimate-exclusions.json")
        XCTAssertEqual(paths.snapshot.path, "/tmp/home/Library/Application Support/ksef-daily-fetch/widget.json")
        XCTAssertEqual(paths.defaultDataDir.path, "/tmp/home/Documents/KSeF")
    }
}
