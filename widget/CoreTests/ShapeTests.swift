import XCTest
@testable import KsefCore

struct ShapesFixture: Decodable {
    let settings: String
    let identity: String
    let state: String
    let ledgerLine: String
    let ledgerState: String
    let snapshot: String

    static func load() throws -> ShapesFixture {
        try Fixtures.json("shapes-2026-12.json", as: ShapesFixture.self)
    }

    func transformed(_ transform: (String) -> String) -> ShapesFixture {
        ShapesFixture(
            settings: transform(settings), identity: transform(identity), state: transform(state), ledgerLine: transform(ledgerLine),
            ledgerState: transform(ledgerState), snapshot: transform(snapshot)
        )
    }
}

final class ShapeTests: XCTestCase {
    private let settings = Settings(nip: "5265877635", environment: .prod, startDate: "2026-02-01", dataDir: "/Volumes/Example/KSeF", verified: true)
    private let checkpoint = "2026-12-15T09:00:00.1234567+00:00"
    private let exampleNumber = "5265877635-20261120-0123456789AB-CD"

    private func write(_ shapes: ShapesFixture) throws -> URL {
        let dir = try temporaryDirectory()
        for (file, content) in [
            ("settings.json", shapes.settings), ("identity.json", shapes.identity), ("state.json", shapes.state),
            ("ledger.jsonl", shapes.ledgerLine), ("ledger-state.json", shapes.ledgerState), ("widget.json", shapes.snapshot),
        ] {
            try Data(content.utf8).write(to: dir.appendingPathComponent(file))
        }
        return dir
    }

    private func assertLoads(_ shapes: ShapesFixture, file: StaticString = #filePath, line: UInt = #line) throws {
        let dir = try write(shapes)

        XCTAssertEqual(try SettingsFile.load(dir.appendingPathComponent("settings.json")), settings, file: file, line: line)
        XCTAssertEqual(try checkDataFolder(dir, settings: settings), 1, file: file, line: line)
        var other = settings
        other.nip = "1111111111"
        XCTAssertThrowsError(try checkDataFolder(dir, settings: other), file: file, line: line)
        XCTAssertEqual(try Store.open(dataDir: dir, now: { Date() }).checkpoint, checkpoint, file: file, line: line)

        let ledger = try Ledger.open(dataDir: dir)
        XCTAssertEqual(ledger.entries, [
            LedgerEntry(
                ksefNumber: exampleNumber, subjectType: .buyer, issueDate: "2026-11-20", invoiceType: "Vat", currency: "PLN",
                netAmount: 43.6, grossAmount: 53.63, vatAmount: 10.03
            ),
        ], file: file, line: line)
        XCTAssertEqual(ledger.checkpoint(.buyer), checkpoint, file: file, line: line)
        XCTAssertEqual(ledger.checkpoint(.seller), checkpoint, file: file, line: line)
        XCTAssertEqual(ledger.completeAt, "2026-12-15T09:00:41.123Z", file: file, line: line)
        XCTAssertEqual(
            ledger.skipped, [SkippedInvoice(subjectType: .seller, ksefNumber: "5265877635-20261120-0123456789AB-CE")], file: file, line: line
        )

        let status = try XCTUnwrap(readSnapshotStatus(dir.appendingPathComponent("widget.json")), file: file, line: line)
        XCTAssertEqual(status.status, .complete, file: file, line: line)
        XCTAssertEqual(KsefTime.millis(status.updatedAt), KsefTime.millis("2026-12-15T09:00:41.123Z"), file: file, line: line)
    }

    func testTodaysShapesLoad() throws {
        try assertLoads(try ShapesFixture.load())
    }

    func testUnknownKeysAreIgnored() throws {
        let withFutureKeys = try ShapesFixture.load().transformed { $0.replacingOccurrences(of: "{", with: "{\"futureKey\":1,") }
        XCTAssertTrue(withFutureKeys.ledgerLine.hasPrefix("{\"futureKey\":1,\"ksefNumber\""))
        try assertLoads(withFutureKeys)

        let golden = try FormatsFixture.load().indexLines[0]
        let decoder = JSONDecoder()
        let plain = try decoder.decode(IndexEntry.self, from: Data(golden.utf8))
        let extended = try decoder.decode(IndexEntry.self, from: Data(golden.replacingOccurrences(of: "{", with: "{\"futureKey\":1,").utf8))
        XCTAssertEqual(extended, plain)
    }

    func testRoundTrips() throws {
        let shapes = try ShapesFixture.load()
        let dir = try write(shapes)

        let settingsURL = dir.appendingPathComponent("settings.json")
        let loaded = try XCTUnwrap(SettingsFile.load(settingsURL))
        try SettingsFile.save(loaded, to: settingsURL)
        XCTAssertEqual(try SettingsFile.load(settingsURL), loaded)

        let ledger = try Ledger.open(dataDir: dir)
        try ledger.writeCheckpoint(.buyer, checkpoint)
        XCTAssertEqual(try text(dir.appendingPathComponent("ledger-state.json")), shapes.ledgerState)
    }
}
