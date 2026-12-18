import AppKit
import KsefCore
import SwiftUI
import XCTest

private let width: CGFloat = 820
private let number = "1234567890-20261210-ABCDEF012345-01"
private let viewUrl = URL(string: "https://qr-test.ksef.mf.gov.pl/invoice/1234567890/10-12-2026/AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-AbCdE")
private let fileURL = URL(fileURLWithPath: "/tmp/ksef-render/invoices/2026/12/\(number).xml")
private let folderURL = URL(fileURLWithPath: "/tmp/ksef-render")

// The view is hosted in a never-shown window and its layer is cached, as in SummaryRenderTests.
@MainActor
final class InvoiceRenderTests: XCTestCase {
    private let noActions = InvoiceActions(openLink: { _ in }, showInFinder: { _ in }, openFolder: { _ in })

    private func fixture(_ name: String, _ edits: [(String, String)] = []) throws -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CoreTests/InvoiceFixtures/\(name).xml")
        var text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        for (old, new) in edits {
            XCTAssertTrue(text.contains(old), old)
            text = text.replacingOccurrences(of: old, with: new)
        }
        return Data(text.utf8)
    }

    private func result(_ xml: Data) -> Result<InvoiceDocument, InvoiceReadFailure> {
        invoiceDocument(xml: xml, facts: InvoiceFacts(
            ksefNumber: number, issueDate: "2026-12-10", invoiceNumber: "FV/2026/12/0101",
            permanentStorageDate: "2026-12-10T09:15:00.1234567+00:00", viewUrl: viewUrl, fileURL: fileURL
        ))
    }

    private func document(_ name: String, _ edits: [(String, String)] = []) throws -> InvoiceDocument {
        try result(fixture(name, edits)).get()
    }

    private func failure(_ kind: InvoiceFailureKind, _ text: String, tone: SummaryTone = .error, viewUrl: URL? = viewUrl, fileURL: URL? = fileURL) -> InvoiceFailure {
        InvoiceFailure(kind: kind, text: text, tone: tone, viewUrl: viewUrl, fileURL: fileURL, folderURL: folderURL)
    }

    // MARK: renders

    func testRenderFull() throws {
        let document = try document("fa3-full")
        XCTAssertEqual(document.title, "Faktura nr " + "\u{2068}FV/2026/12/0001\u{2069}")
        try render(.document(document), name: "invoice-full", height: 5000)
    }

    func testRenderFullDark() throws {
        try render(.document(try document("fa3-full")), name: "invoice-full-dark", appearance: .darkAqua, height: 5000)
    }

    func testRenderCorrection() throws {
        let document = try document("fa3-kor", [("<P_11>-25.60</P_11><P_12>23</P_12>", "<P_11>-25.60</P_11><P_12>23</P_12><StanPrzed>1</StanPrzed>")])
        XCTAssertEqual(document.lines.map(\.beforeCorrection), [false, true])
        try render(.document(document), name: "invoice-correction", height: 1100)
    }

    func testRenderEur() throws {
        let document = try document("fa3-eur")
        XCTAssertTrue(document.showsPlnVat)
        try render(.document(document), name: "invoice-eur", height: 950)
    }

    func testRenderGross() throws {
        let document = try document("fa3-gross")
        XCTAssertTrue(document.grossBased)
        try render(.document(document), name: "invoice-gross", height: 1050)
    }

    func testRenderHostile() throws {
        let document = try document("fa3-minimal", [
            ("<P_2>FV/2026/12/0002</P_2>", "<P_2>**x** [y](https://e.example)&#x202E;abc</P_2>"),
            ("<Nazwa>Dostawca Przykładowy Sp. z o.o.</Nazwa>", "<Nazwa>" + String(repeating: "A", count: 600) + "</Nazwa>"),
            ("<P_1>2026-12-10</P_1>", "<P_1>2026-12-10</P_1><P_1M>a&#10;b</P_1M>"),
            ("</RodzajFaktury>", "</RodzajFaktury><DodatkowyOpis><Klucz>Do zapłaty</Klucz><Wartosc>0,00 PLN</Wartosc></DodatkowyOpis>"),
        ])
        XCTAssertEqual(document.total.first?.value, "123,00 PLN")
        XCTAssertEqual(document.tail.first { $0.style == .issuer }?.fields.count, 1)
        try render(.document(document), name: "invoice-hostile", height: 1150)
    }

    func testRenderStackedMarks() throws {
        let mark = "\u{0301}"
        let stackedLine = String(repeating: "a" + String(repeating: mark, count: 60), count: 40)
        let document = try document("fa3-minimal", [
            ("<Nazwa>Dostawca Przykładowy Sp. z o.o.</Nazwa>", "<Nazwa>Z" + String(repeating: mark, count: 200) + "</Nazwa>"),
            ("<P_7>Usługa przykładowa</P_7>", "<P_7>" + stackedLine + "</P_7>"),
        ])
        XCTAssertEqual(document.lines.first?.name, String(repeating: "a" + String(repeating: mark, count: 4), count: 40))
        XCTAssertEqual(try XCTUnwrap(document.head.first { $0.title == "Sprzedawca" }).fields.first?.value, "Z" + String(repeating: mark, count: 4))
        try render(.document(document), name: "invoice-stacked-marks", height: 1150)
    }

    func testRenderFiveHundredLines() throws {
        let text = String(decoding: try fixture("fa3-minimal"), as: UTF8.self)
        let start = try XCTUnwrap(text.range(of: "<FaWiersz>"))
        let end = try XCTUnwrap(text.range(of: "</FaWiersz>"))
        let row = String(text[start.lowerBound..<end.upperBound])
        let rows = (1...500).map { row.replacingOccurrences(of: "<NrWierszaFa>1</NrWierszaFa>", with: "<NrWierszaFa>\($0)</NrWierszaFa>") }
        let xml = Data(text.replacingOccurrences(of: row, with: rows.joined()).utf8)
        let document = try result(xml).get()
        XCTAssertEqual(document.lines.count, 500)
        try render(.document(document), name: "invoice-500-lines", height: 700)
    }

    func testRenderHashMismatch() throws {
        try render(
            .failure(failure(.hash, "Plik faktury ma inny skrót SHA-256 niż zapisany przy pobraniu — podgląd wyłączony.")),
            name: "invoice-hash-mismatch", height: 500
        )
    }

    func testRenderSalePending() throws {
        let pending = failure(
            .salePending, "Ta faktura sprzedaży nie została jeszcze pobrana — aplikacja pobiera je stopniowo, do 30 na godzinę.",
            tone: .warning, viewUrl: nil, fileURL: nil
        )
        try render(.failure(pending), name: "invoice-sale-pending", height: 500)
    }

    func testRenderNotConfigured() throws {
        let notConfigured = InvoiceFailure.notConfigured(viewUrl: viewUrl)
        XCTAssertNil(notConfigured.folderURL)
        XCTAssertNil(notConfigured.fileURL)
        XCTAssertEqual(notConfigured.viewUrl, viewUrl)
        try render(.failure(notConfigured), name: "invoice-not-configured", height: 500)
    }

    func testRenderDoctype() throws {
        guard case .failure(let read) = result(Data("<!DOCTYPE x><Faktura/>".utf8)) else { return XCTFail("a DOCTYPE must not parse") }
        XCTAssertEqual(read.kind, .doctype)
        try render(.failure(failure(read.kind, read.text)), name: "invoice-doctype", height: 500)
    }

    func testRenderToolbarWithDocument() throws {
        let document = try document("fa3-full")
        try render(state: InvoiceViewState(phase: .document(document)), name: "invoice-toolbar", height: 500)
    }

    func testRenderToolbarWhilePreparingThePdf() throws {
        let document = try document("fa3-full")
        try render(state: InvoiceViewState(phase: .document(document), preparingPdf: true), name: "invoice-toolbar-preparing", height: 500)
    }

    func testRenderKsefNumberCopied() throws {
        let document = try document("fa3-full")
        try render(state: InvoiceViewState(phase: .document(document), copied: .ksefNumber), name: "invoice-ksef-copied", height: 700)
    }

    func testRenderToolbarAfterCopyingTheInvoice() throws {
        let document = try document("fa3-full")
        try render(state: InvoiceViewState(phase: .document(document), copied: .invoice), name: "invoice-toolbar-copied", height: 500)
    }

    func testRenderStepperWithThreeInvoices() throws {
        let document = try document("fa3-full")
        try render(state: InvoiceViewState(phase: .document(document), stepper: InvoiceStepper(count: 3, index: 1)), name: "invoice-stepper", height: 500)
        let failed = failure(.notInIndex, "Tej faktury nie ma w pliku index.jsonl.", viewUrl: nil, fileURL: nil)
        try render(state: InvoiceViewState(phase: .failure(failed), stepper: InvoiceStepper(count: 3, index: 2)), name: "invoice-stepper-failure", height: 500)
    }

    // MARK: helper

    /// Hosts the whole window content at a fixed height: a lazy stack outside a live scroll view cannot report its own.
    private func render(
        _ phase: InvoiceViewState.Phase, name: String, appearance: NSAppearance.Name = .aqua, height: CGFloat
    ) throws {
        try render(state: InvoiceViewState(phase: phase), name: name, appearance: appearance, height: height)
    }

    private func render(
        state: InvoiceViewState, name: String, appearance: NSAppearance.Name = .aqua, height: CGFloat
    ) throws {
        let size = NSSize(width: width, height: height)
        guard let directory = ProcessInfo.processInfo.environment["SETTINGS_RENDER_DIR"] else {
            throw XCTSkip("set TEST_RUNNER_SETTINGS_RENDER_DIR to render PNGs")
        }
        let content = InvoiceView(state: state, actions: noActions)
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
        let view = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = view
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()

        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        XCTAssertEqual(bitmap.size.width, width)
        XCTAssertGreaterThan(bitmap.size.height, 200)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }
}
