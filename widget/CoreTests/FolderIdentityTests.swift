import XCTest
@testable import KsefCore

final class FolderIdentityTests: XCTestCase {
    private let settings = Settings(nip: "5265877635", environment: .prod, startDate: "2026-02-01", dataDir: "/Volumes/Example/KSeF", verified: true)

    private func folder(identity: String) throws -> URL {
        let dir = try temporaryDirectory()
        try Data(identity.utf8).write(to: dir.appendingPathComponent("identity.json"))
        return dir
    }

    func testFormatVersionMissingIsOne() throws {
        let dir = try folder(identity: try ShapesFixture.load().identity)

        XCTAssertEqual(try checkDataFolder(dir, settings: settings), 1)
        XCTAssertNil(try checkDataFolder(try temporaryDirectory(), settings: settings))
    }

    func testANewerFolderIsRefused() throws {
        let dir = try folder(identity: "{\"nip\":\"5265877635\",\"environment\":\"prod\",\"formatVersion\":3}\n")

        XCTAssertThrowsError(try checkDataFolder(dir, settings: settings)) {
            XCTAssertEqual(errorMessage($0), "Folder faktur zapisała nowsza wersja aplikacji (format 3) — zaktualizuj aplikację.")
        }
    }

    func testTheMarkerWritesVersionTwo() throws {
        let dir = try temporaryDirectory()

        try writeDataFolderMarker(dir, settings: settings)

        XCTAssertEqual(try text(dir.appendingPathComponent("identity.json")), "{\"nip\":\"5265877635\",\"environment\":\"prod\",\"formatVersion\":2}\n")
        XCTAssertEqual(try checkDataFolder(dir, settings: settings), 2)
    }

    func testAFolderWithLedgerFilesButNoMarkerIsStampedVersionOne() throws {
        let dir = try temporaryDirectory()
        try Data("{}\n".utf8).write(to: dir.appendingPathComponent("ledger-state.json"))
        let adopted = Settings(nip: "5265877635", environment: .prod, startDate: "2026-02-01", dataDir: dir.path, verified: true)

        try adoptDataFolder(adopted)

        XCTAssertEqual(try text(dir.appendingPathComponent("identity.json")), "{\"nip\":\"5265877635\",\"environment\":\"prod\"}\n")
        XCTAssertEqual(try checkDataFolder(dir, settings: adopted), 1)
        XCTAssertTrue(ledgerNeedsRebuild(dir, formatVersion: 1))
    }

    func testAnEmptyFolderIsStampedVersionTwo() throws {
        let dir = try temporaryDirectory()
        let adopted = Settings(nip: "5265877635", environment: .prod, startDate: "2026-02-01", dataDir: dir.path, verified: true)

        try adoptDataFolder(adopted)

        XCTAssertEqual(try checkDataFolder(dir, settings: adopted), 2)
        XCTAssertFalse(ledgerNeedsRebuild(dir, formatVersion: 2))
    }

    func testOnlyAStateWithoutSinceNeedsARebuildInAVersionTwoFolder() throws {
        let dir = try temporaryDirectory()
        let state = dir.appendingPathComponent("ledger-state.json")
        XCTAssertFalse(ledgerNeedsRebuild(dir, formatVersion: 2))
        try Data("{\"completeAt\":\"2026-11-26T13:00:41.123Z\"}\n".utf8).write(to: state)
        XCTAssertTrue(ledgerNeedsRebuild(dir, formatVersion: 2))
        try Data("{\"since\":2025}\n".utf8).write(to: state)
        XCTAssertFalse(ledgerNeedsRebuild(dir, formatVersion: 2))
        try Data("garbage".utf8).write(to: state)
        XCTAssertFalse(ledgerNeedsRebuild(dir, formatVersion: 2))
        XCTAssertFalse(ledgerNeedsRebuild(dir, formatVersion: nil))
    }
}
