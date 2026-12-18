import XCTest
@testable import KsefCore

/// The widget's decoder (`Shared/Snapshot.swift`) against the Core writer.
final class ContractTests: XCTestCase {
    private let now = instant("2026-11-26T13:00:00.000Z")

    private func entry(_ n: Int) -> IndexEntry {
        IndexEntry(
            ksefNumber: "K\(n)", invoiceNumber: "FV/\(n)", issueDate: "2026-11-20", sellerNip: "1111111111", sellerName: "Sprzedawca \(n)",
            grossAmount: 1230, currency: "PLN", permanentStorageDate: "2026-11-20T09:00:00.1234567+00:00",
            invoiceHash: "UtQp9Gpc51y+u3xApZjIjgkpZ01js+J8KflSPW8WzIE=", file: "invoices/2026/11/K\(n).xml",
            savedAt: "2026-11-26T12:00:00.000Z"
        )
    }

    private func roundTrip(
        yearSummary: YearSummaryLine?, credentialNotice: String?, credentialExpired: Bool = false
    ) throws -> (WidgetSnapshot, Snapshot) {
        let written = buildSnapshot(
            status: .partial, reason: "x", failureKey: "k", invoices: [widgetInvoice(entry(1), .prod), widgetInvoice(entry(2), .prod)],
            now: now, yearSummary: yearSummary, credentialNotice: credentialNotice, credentialExpired: credentialExpired
        )
        let url = try temporaryDirectory().appendingPathComponent("widget.json")
        try writeSnapshot(written, to: url)
        return (written, try SnapshotFile.decode(Data(contentsOf: url)))
    }

    func testTheWidgetDecodesWhatTheWriterWrites() throws {
        let summary = YearSummaryLine(text: "2026 netto · wydatki 43,60 PLN · przychody 0,00 PLN", warning: true)
        for (yearSummary, notice) in [(summary, "Certyfikat KSeF wygasł 26.12.2026 19:29 — wybierz nowy w Ustawieniach."), (nil, nil)] {
            let (written, decoded) = try roundTrip(yearSummary: yearSummary, credentialNotice: notice)
            XCTAssertEqual(KsefTime.iso(decoded.updatedAt), written.updatedAt)
            XCTAssertEqual(decoded.status.rawValue, written.status.rawValue)
            XCTAssertEqual(decoded.reason, written.reason)
            XCTAssertEqual(decoded.today, written.today)
            XCTAssertEqual(decoded.savedToday, written.savedToday)
            XCTAssertEqual(decoded.yearSummary.map { YearSummaryLine(text: $0.text, warning: $0.warning) }, written.yearSummary)
            XCTAssertEqual(decoded.credentialNotice, written.credentialNotice)
            XCTAssertEqual(decoded.invoices.count, written.invoices.count)
            for (widget, core) in zip(decoded.invoices, written.invoices) {
                XCTAssertEqual(widget.ksefNumber, core.ksefNumber)
                XCTAssertEqual(widget.seller, core.seller)
                XCTAssertEqual(widget.sellerNip, core.sellerNip)
                XCTAssertEqual(widget.sellerNip, "1111111111")
                XCTAssertEqual(widget.amount, core.amount)
                XCTAssertEqual(widget.issueDate, core.issueDate)
                XCTAssertEqual(widget.viewUrl, core.viewUrl)
            }
        }
    }

    func testTheWidgetDecodesTheExpiredMark() throws {
        let notice = "Certyfikat KSeF wygasł 26.12.2026 19:29 — wybierz nowy w Ustawieniach."
        XCTAssertEqual(try roundTrip(yearSummary: nil, credentialNotice: notice, credentialExpired: true).1.credentialExpired, true)
        XCTAssertNil(try roundTrip(yearSummary: nil, credentialNotice: notice).1.credentialExpired)
    }

    func testTheWidgetDecodesAHundredRows() throws {
        let written = buildSnapshot(
            status: .complete, reason: nil, failureKey: nil, invoices: (1...120).map { widgetInvoice(entry($0), .prod) }, now: now, limit: 100
        )
        let url = try temporaryDirectory().appendingPathComponent("widget.json")
        try writeSnapshot(written, to: url)

        let decoded = try SnapshotFile.decode(Data(contentsOf: url))

        XCTAssertEqual(written.invoices.count, 100)
        XCTAssertEqual(decoded.invoices.map(\.ksefNumber), written.invoices.map(\.ksefNumber))
        XCTAssertEqual(decoded.invoices.first?.ksefNumber, "K120")
    }

    func testTheWidgetStillDecodesTheFrozenSnapshot() throws {
        let decoded = try SnapshotFile.decode(Data(FormatsFixture.load().snapshotJson.utf8))
        XCTAssertEqual(decoded.status, .failed)
        XCTAssertEqual(decoded.invoices.count, 3)
        XCTAssertNil(decoded.invoices[0].sellerNip)
        XCTAssertNil(decoded.credentialNotice)
        XCTAssertNil(decoded.credentialExpired)
    }
}
