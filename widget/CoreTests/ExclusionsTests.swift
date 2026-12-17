import XCTest
@testable import KsefCore

private let A = "2222222222-20261201-000001123456-AB"
private let B = "2222222222-20261202-000002123456-AB"

final class ExclusionsTests: XCTestCase {
    private func url() throws -> URL { try temporaryDirectory().appendingPathComponent("app/estimate-exclusions.json") }

    func testWritesAndReadsTheListPrivately() throws {
        let file = try url()

        try setEstimateExclusion(B, excluded: true, url: file)
        try setEstimateExclusion(A, excluded: true, url: file)

        XCTAssertEqual(try text(file), "{\"excluded\":[\"\(A)\",\"\(B)\"]}\n")
        XCTAssertEqual(try permissions(file), 0o600)
        XCTAssertEqual(try permissions(file.deletingLastPathComponent()), 0o700)
        XCTAssertEqual(readEstimateExclusions(file).excluded, [A, B])

        try setEstimateExclusion(A, excluded: false, url: file)
        XCTAssertEqual(try text(file), "{\"excluded\":[\"\(B)\"]}\n")
        XCTAssertFalse(readEstimateExclusions(file).unreadable)
    }

    func testAMissingFileMeansNothingIsExcluded() throws {
        let result = readEstimateExclusions(try url())

        XCTAssertEqual(result.excluded, [])
        XCTAssertFalse(result.unreadable)
    }

    func testAnUnreadableFileIsReportedAndRewrittenAtTheNextToggle() throws {
        let file = try url()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: file)

        let result = readEstimateExclusions(file)
        XCTAssertEqual(result.excluded, [])
        XCTAssertTrue(result.unreadable)

        try setEstimateExclusion(A, excluded: true, url: file)
        XCTAssertEqual(try text(file), "{\"excluded\":[\"\(A)\"]}\n")
        XCTAssertFalse(readEstimateExclusions(file).unreadable)
    }

    func testAnUnknownKeyIsIgnored() throws {
        let file = try url()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{\"excluded\":[\"\(A)\"],\"note\":{\"x\":1}}\n".utf8).write(to: file)

        let result = readEstimateExclusions(file)

        XCTAssertEqual(result.excluded, [A])
        XCTAssertFalse(result.unreadable)
    }

    func testAFileWithoutTheKeyIsAnEmptyList() throws {
        let file = try url()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: file)

        XCTAssertEqual(readEstimateExclusions(file).excluded, [])
        XCTAssertFalse(readEstimateExclusions(file).unreadable)
    }

    func testABadNumberThrowsAndWritesNothing() throws {
        let file = try url()

        for bad in ["../../x", "", "2222222222-20261201-000001123456-ABC"] {
            XCTAssertThrowsError(try setEstimateExclusion(bad, excluded: true, url: file)) {
                XCTAssertEqual(errorMessage($0), "Nieprawidłowy numer KSeF")
            }
        }
        XCTAssertFalse(exists(file))
    }

    func testTheDisclaimerIsPinned() {
        XCTAssertEqual(
            summaryDisclaimer,
            "To szacunek, nie rozliczenie podatkowe. Liczony tylko z faktur w KSeF, według miesiąca wystawienia faktury — VAT i przychód "
                + "mogą należeć do innego miesiąca (np. gdy fakturę wystawiasz po wykonaniu usługi), a VAT naliczony można odliczyć także "
                + "później. Nie uwzględnia sprzedaży zaewidencjonowanej tylko na kasie fiskalnej, zakupów spoza KSeF (np. z zagranicy), "
                + "ograniczeń w odliczaniu VAT (np. 50% przy samochodach), składek ZUS i zdrowotnej ani innych odliczeń. VAT obejmuje "
                + "faktury w walutach obcych (KSeF podaje VAT w złotych); ryczałt liczony jest tylko z faktur w złotych. Ryczałt liczony "
                + "za ten sam okres co VAT i według jednej stawki — przy kilku stawkach to przybliżenie. Sprawdź kwoty w swojej ewidencji "
                + "lub u księgowej."
        )
    }
}
