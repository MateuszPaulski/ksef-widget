import AppKit
import KsefCore
import PDFKit
import SwiftUI
import XCTest

private let number = "1234567890-20261210-ABCDEF012345-01"
private let a4 = CGSize(width: 595.28, height: 841.89)

// In memory only: no window, no panel, no file. The PDF is made with ImageRenderer into a Quartz context over a Data consumer.
@MainActor
final class InvoicePDFTests: XCTestCase {
    private func quartzPdf(_ text: String) throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var box = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        ImageRenderer(content: Text(verbatim: text).font(.system(size: 9)).environment(\.colorScheme, .light))
            .render { _, draw in draw(context) }
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    // MARK: documents

    private func fixture(_ name: String, _ edits: [(String, String)] = []) throws -> String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CoreTests/InvoiceFixtures/\(name).xml")
        var text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        for (old, new) in edits {
            XCTAssertTrue(text.contains(old), old)
            text = text.replacingOccurrences(of: old, with: new)
        }
        return text
    }

    private func document(xml text: String, viewUrl: URL? = nil) throws -> InvoiceDocument {
        let facts = InvoiceFacts(
            ksefNumber: number, issueDate: "2026-12-10", invoiceNumber: "FV/2026/12/0101",
            permanentStorageDate: "2026-12-10T09:15:00.1234567+00:00", viewUrl: viewUrl,
            fileURL: URL(fileURLWithPath: "/tmp/ksef-render/invoices/2026/12/\(number).xml")
        )
        return try invoiceDocument(xml: Data(text.utf8), facts: facts).get()
    }

    private func document(_ name: String, _ edits: [(String, String)] = []) throws -> InvoiceDocument {
        try document(xml: fixture(name, edits))
    }

    private func hostile(viewUrl: URL? = nil) throws -> InvoiceDocument {
        try document(xml: fixture("fa3-minimal", [
            ("<P_2>FV/2026/12/0002</P_2>", "<P_2>**x** [y](https://e.example)&#x202E;abc</P_2>"),
            ("<Nazwa>Dostawca Przykładowy Sp. z o.o.</Nazwa>", "<Nazwa>https://evil.example/" + String(repeating: "A", count: 600) + "</Nazwa>"),
            ("<P_1>2026-12-10</P_1>", "<P_1>2026-12-10</P_1><P_1M>a&#10;b</P_1M>"),
            ("</RodzajFaktury>", "</RodzajFaktury><DodatkowyOpis><Klucz>Do zapłaty</Klucz><Wartosc>https://pay.example/x 0,00 PLN</Wartosc></DodatkowyOpis>"),
        ]), viewUrl: viewUrl)
    }

    private func lines(_ count: Int) throws -> InvoiceDocument {
        let text = try fixture("fa3-minimal")
        let start = try XCTUnwrap(text.range(of: "<FaWiersz>"))
        let end = try XCTUnwrap(text.range(of: "</FaWiersz>"))
        let row = String(text[start.lowerBound..<end.upperBound])
        let rows = (1...count).map { row.replacingOccurrences(of: "<NrWierszaFa>1</NrWierszaFa>", with: "<NrWierszaFa>\($0)</NrWierszaFa>") }
        return try document(xml: text.replacingOccurrences(of: row, with: rows.joined()))
    }

    private func fiveHundredLines() throws -> InvoiceDocument { try lines(500) }

    private func pdf(_ data: Data) throws -> PDFDocument { try XCTUnwrap(PDFDocument(data: data)) }

    private func strings(_ document: PDFDocument) -> [String] {
        (0..<document.pageCount).map { document.page(at: $0)?.string ?? "" }
    }

    private func height(of view: some View) -> CGFloat {
        var height: CGFloat = 0
        ImageRenderer(content: view).render { size, _ in height = size.height }
        return height
    }

    private func bitmap(_ page: PDFPage, scale: CGFloat = 1) throws -> NSBitmapImageRep {
        let image = page.thumbnail(of: CGSize(width: 595 * scale, height: 842 * scale), for: .mediaBox)
        return try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
    }

    /// Repeats the first `<tag>…</tag>` element `count` times; `vary` makes each copy distinct.
    private func repeating(_ name: String, tag: String, count: Int, vary: (String, Int) -> String = { text, _ in text }) throws -> InvoiceDocument {
        let text = try fixture(name)
        let start = try XCTUnwrap(text.range(of: "<\(tag)>"))
        let end = try XCTUnwrap(text.range(of: "</\(tag)>"))
        let element = String(text[start.lowerBound..<end.upperBound])
        let copies = (1...count).map { vary(element, $0) }.joined()
        return try document(xml: text.replacingOccurrences(of: element, with: copies))
    }

    private func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func assertEveryPageFits(_ document: InvoiceDocument, file: StaticString = #filePath, line: UInt = #line) throws {
        let layout = try XCTUnwrap(InvoicePDF.layout(for: document), file: file, line: line)
        let pages = try XCTUnwrap(layout.breaks, file: file, line: line).pages.count
        for page in 0..<pages {
            let drawn = height(of: InvoicePDF.pageContent(layout, page: page)) * InvoicePDF.scale
            XCTAssertLessThanOrEqual(drawn, InvoicePDF.pageHeight + 0.5, "page \(page + 1)", file: file, line: line)
        }
    }

    // MARK: the maker

    func testPdfTextIsExtractable() throws {
        let minimal = try pdf(InvoicePDF.make(document("fa3-minimal")))
        XCTAssertEqual(minimal.pageCount, 1)
        let text = try XCTUnwrap(minimal.page(at: 0)?.string)
        for expected in [
            "Faktura nr", number, "Należność ogółem", "123,00", "Podgląd pliku XML z KSeF, nie oficjalna wizualizacja", "Strona 1 z 1",
        ] {
            XCTAssertTrue(text.contains(expected), expected + "\n" + text)
        }

        let full = try document("fa3-full")
        let pages = try XCTUnwrap(InvoicePDF.pageBreaks(for: full)).pages.count
        let made = try pdf(InvoicePDF.make(full))
        XCTAssertEqual(made.pageCount, pages)
        XCTAssertTrue(strings(made)[0].contains("Strona 1 z \(pages)"))
        XCTAssertTrue(strings(made).joined().contains("460,15"))
    }

    func testFiveHundredLinesPaginateWithRepeatedHeaders() throws {
        let document = try fiveHundredLines()
        let breaks = try XCTUnwrap(InvoicePDF.pageBreaks(for: document))
        let made = try pdf(InvoicePDF.make(document))
        XCTAssertEqual(made.pageCount, breaks.pages.count)
        XCTAssertGreaterThanOrEqual(made.pageCount, 2)
        for index in 0..<made.pageCount {
            let box = try XCTUnwrap(made.page(at: index)).bounds(for: .mediaBox)
            XCTAssertEqual(box.width, 595.28, accuracy: 0.01)
            XCTAssertEqual(box.height, 841.89, accuracy: 0.01)
        }
        let texts = strings(made)
        for text in texts.dropFirst() { XCTAssertTrue(text.contains("Cena jedn. netto")) }
        XCTAssertTrue(texts.last?.contains("Strona \(texts.count) z \(texts.count)") == true)
    }

    // MARK: sections break between rows

    func testThirtyCorrectedInvoicesBreakBetweenRowsAndRepeatTheCaption() throws {
        let document = try repeating("fa3-kor", tag: "DaneFaKorygowanej", count: 30) {
            $0.replacingOccurrences(of: "FV/2026/12/0101", with: "FV/2026/12/\(1000 + $1)")
        }
        let section = try XCTUnwrap((document.head + document.tail).max { $0.fields.count < $1.fields.count })
        XCTAssertGreaterThanOrEqual(section.fields.count, 60)
        let made = try pdf(InvoicePDF.make(document))
        XCTAssertGreaterThan(made.pageCount, 1)
        let texts = strings(made)
        XCTAssertTrue(normalized(texts[1]).hasPrefix(section.title), texts[1])
        XCTAssertTrue(texts.joined().contains("FV/2026/12/1030"))
        try assertEveryPageFits(document)
    }

    func testTwentyBankAccountsAndFifteenRegistersFit() throws {
        for (tag, count) in [("RachunekBankowy", 20), ("Rejestry", 15)] {
            let document = try repeating("fa3-full", tag: tag, count: count) {
                $0.replacingOccurrences(of: "000000000", with: String(format: "%09d", $1))
            }
            let made = try pdf(InvoicePDF.make(document))
            XCTAssertGreaterThan(made.pageCount, 1, tag)
            try assertEveryPageFits(document)
        }
    }

    func testTheIssuerCaptionRepeatsOnEveryPageOfThatPart() throws {
        let document = try repeating("fa3-full", tag: "DodatkowyOpis", count: 50) {
            $0.replacingOccurrences(of: "Numer seryjny", with: "Opis numer \($1)")
        }
        let heading = "Informacje od wystawcy faktury"
        let caption = "Tekst wpisany przez wystawcę — aplikacja go nie sprawdza."
        let texts = strings(try pdf(InvoicePDF.make(document))).map(normalized)
        let carrying = texts.filter { $0.contains("Opis numer") }
        XCTAssertGreaterThanOrEqual(carrying.count, 2)
        for text in carrying {
            XCTAssertTrue(text.contains(heading), text)
            XCTAssertTrue(text.contains(caption), text)
        }
        try assertEveryPageFits(document)
    }

    func testASingleRowTallerThanAPageStillFails() throws {
        let unit = try document("fa3-full", [("<P_8A>usł.</P_8A>", "<P_8A>" + String(repeating: "W", count: 256) + "</P_8A>")])
        XCTAssertThrowsError(try InvoicePDF.make(unit)) { XCTAssertEqual($0 as? InvoicePDF.Failure, .doesNotFit) }

        let waybills = (1...50).map { "<WZ>" + String(repeating: String($0 % 10), count: 256) + "</WZ>" }.joined()
        let many = try document("fa3-full", [("<FaWiersz><NrWierszaFa>1</NrWierszaFa>", waybills + "<FaWiersz><NrWierszaFa>1</NrWierszaFa>")])
        XCTAssertThrowsError(try InvoicePDF.make(many)) { XCTAssertEqual($0 as? InvoicePDF.Failure, .doesNotFit) }
    }

    func testPdfPagesHaveNoAnnotations() throws {
        for document in [try document("fa3-full"), try hostile()] {
            let made = try pdf(InvoicePDF.make(document))
            for index in 0..<made.pageCount { XCTAssertTrue(made.page(at: index)?.annotations.isEmpty == true) }
        }
    }

    func testPdfCarriesNoInvoiceMetadata() throws {
        let attributes = try pdf(InvoicePDF.make(document("fa3-full"))).documentAttributes ?? [:]
        let keys = Set(attributes.keys.compactMap { $0 as? String })
        let forbidden: [PDFDocumentAttribute] = [.titleAttribute, .authorAttribute, .subjectAttribute, .keywordsAttribute, .creatorAttribute]
        for key in forbidden { XCTAssertFalse(keys.contains(key.rawValue), key.rawValue) }
        XCTAssertTrue(keys.isSubset(of: quartzKeys), "\(keys.subtracting(quartzKeys).sorted())")
    }

    // An explicit allow-list: a key that Quartz adds on another macOS version fails here, and the reviewer decides whether it is inert.
    func testTheRawPdfHasNoActiveContent() throws {
        let url = try XCTUnwrap(URL(string: "https://qr-test.ksef.mf.gov.pl/invoice/1234567890/10-12-2026/AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-AbCdE"))
        let data = try InvoicePDF.make(hostile(viewUrl: url))
        XCTAssertTrue(strings(try pdf(data)).joined().contains("Link weryfikacyjny"))

        let raw = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(raw.contains("/ObjStm"), "object streams would hide keys from the byte search")
        for forbidden in ["/URI", "/JS", "/JavaScript", "/Launch", "/EmbeddedFile", "/AcroForm", "/OpenAction", "/Annots"] {
            XCTAssertFalse(raw.contains(forbidden), forbidden)
        }

        let document = try XCTUnwrap(CGDataProvider(data: data as CFData).flatMap { CGPDFDocument($0) })
        func keys(_ dictionary: CGPDFDictionaryRef?) throws -> Set<String> {
            final class Box { var keys = Set<String>() }
            let box = Box()
            let dictionary = try XCTUnwrap(dictionary)
            CGPDFDictionaryApplyBlock(dictionary, { key, _, info in
                if let info { Unmanaged<Box>.fromOpaque(info).takeUnretainedValue().keys.insert(String(cString: key)) }
                return true
            }, Unmanaged.passUnretained(box).toOpaque())
            return box.keys
        }
        let catalog = try keys(document.catalog)
        let info = try keys(document.info)
        print("PDF catalog keys: \(catalog.sorted()), info keys: \(info.sorted())")
        XCTAssertTrue(catalog.isSubset(of: ["Pages", "Type", "Version"]), "\(catalog.sorted())")
        XCTAssertTrue(info.isSubset(of: ["CreationDate", "ModDate", "Producer"]), "\(info.sorted())")
        XCTAssertGreaterThanOrEqual(document.numberOfPages, 1)
        for number in 1...document.numberOfPages {
            let page = try keys(document.page(at: number)?.dictionary)
            print("PDF page \(number) keys: \(page.sorted())")
            XCTAssertTrue(page.isSubset(of: ["Contents", "Parent", "Resources", "Type", "MediaBox"]), "\(page.sorted())")
        }
    }

    func testHostileTextHasNoBidiOverrideAndStaysLiteral() throws {
        let made = try pdf(InvoicePDF.make(hostile()))
        let text = strings(made).joined().replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "")
        XCTAssertFalse(text.contains("\u{202E}"))
        XCTAssertTrue(text.contains("**x** [y](https://e.example)abc"), text)
        XCTAssertTrue(text.contains("https://evil.example/"))
        XCTAssertTrue(text.contains("https://pay.example/x 0,00 PLN"))
    }

    func testDarkInputStillRendersLight() throws {
        let made = try pdf(InvoicePDF.make(document("fa3-full"), ambient: .dark))
        let rep = try bitmap(try XCTUnwrap(made.page(at: 0)))
        func luminance(_ x: Int, _ y: Int) -> CGFloat {
            let color = rep.colorAt(x: x * rep.pixelsWide / 595, y: y * rep.pixelsHigh / 842)?.usingColorSpace(.sRGB)
            return 0.2126 * (color?.redComponent ?? 0) + 0.7152 * (color?.greenComponent ?? 0) + 0.0722 * (color?.blueComponent ?? 0)
        }
        let corner = rep.colorAt(x: 20 * rep.pixelsWide / 595, y: 20 * rep.pixelsHigh / 842)?.usingColorSpace(.sRGB)
        XCTAssertGreaterThanOrEqual(corner?.redComponent ?? 0, 0.95)
        XCTAssertGreaterThanOrEqual(corner?.greenComponent ?? 0, 0.95)
        XCTAssertGreaterThanOrEqual(corner?.blueComponent ?? 0, 0.95)
        let darkest = (36..<120).flatMap { y in stride(from: 36, to: 560, by: 1).map { luminance($0, y) } }.min() ?? 1
        XCTAssertLessThanOrEqual(darkest, 0.3)
    }

    func testTheCapsFitOnAPage() throws {
        let seller = "<Nazwa>" + String(repeating: "N", count: 512) + "</Nazwa>"
        let contact = "<DaneKontaktowe><Email>" + String(repeating: "e", count: 245) + "@x.example</Email><Telefon>+48 000 000 0000</Telefon></DaneKontaktowe>"
        let document = try document("fa3-minimal", [
            ("<P_7>Usługa przykładowa</P_7>", "<P_7>" + String(String(repeating: "Usługa przykładowa ", count: 27).prefix(512)) + "</P_7>"),
            ("<Nazwa>Dostawca Przykładowy Sp. z o.o.</Nazwa>", seller),
            ("<AdresL1>ul. Przykładowa 1</AdresL1><AdresL2>00-001 Warszawa</AdresL2>",
             "<AdresL1>" + String(repeating: "A", count: 512) + "</AdresL1><AdresL2>" + String(repeating: "B", count: 512) + "</AdresL2>"),
            ("</Adres>\n\t</Podmiot1>", "</Adres>" + String(repeating: contact, count: 3) + "</Podmiot1>"),
            ("</Fa>", "</Fa><Stopka><Informacje><StopkaFaktury>" + String(String(repeating: "Dziękujemy za współpracę. ", count: 135).prefix(3500)) + "</StopkaFaktury></Informacje></Stopka>"),
        ])
        XCTAssertEqual(document.head.first { $0.title == "Sprzedawca" }?.fields.filter { $0.label == "E-mail" }.count, 3)
        XCTAssertNoThrow(try InvoicePDF.make(document))
    }

    func testABlockTallerThanAPageFailsInsteadOfClipping() throws {
        XCTAssertThrowsError(try InvoicePDF.make(document("fa3-full"), pageHeight: 60)) { error in
            XCTAssertEqual(error as? InvoicePDF.Failure, .doesNotFit)
            XCTAssertEqual(error.localizedDescription, "Nie można przygotować PDF: część faktury nie mieści się na stronie.")
        }
    }

    // MARK: width

    private func vatDocument(_ amount: String, thirteenRows: Bool) throws -> InvoiceDocument {
        var rows = "<P_13_1>\(amount)</P_13_1><P_14_1>\(amount)</P_14_1><P_14_1W>\(amount)</P_14_1W>"
        if thirteenRows {
            for suffix in ["2", "3", "4", "5", "6_1", "6_2", "6_3", "7", "8", "9", "10", "11"] {
                rows += "<P_13_\(suffix)>\(amount)</P_13_\(suffix)>"
                if ["2", "3", "4", "5"].contains(suffix) { rows += "<P_14_\(suffix)>\(amount)</P_14_\(suffix)>" }
                if ["2", "3", "4"].contains(suffix) { rows += "<P_14_\(suffix)W>\(amount)</P_14_\(suffix)W>" }
            }
        }
        return try document("fa3-eur", [
            ("<P_13_1>100.00</P_13_1>", rows), ("<P_14_1>23.00</P_14_1><P_14_1W>98.42</P_14_1W>", ""),
        ])
    }

    func testABlockWiderThanThePageFailsInsteadOfBeingCutOff() throws {
        let wide = try vatDocument("1234567890123456789012.12345678", thirteenRows: false)
        XCTAssertEqual(wide.vatRows.count, 1)
        XCTAssertThrowsError(try InvoicePDF.make(wide)) { XCTAssertEqual($0 as? InvoicePDF.Failure, .doesNotFit) }
        XCTAssertNil(InvoicePDF.pageBreaks(for: wide))
    }

    func testTheWidestBlocksStillFit() throws {
        let limit = Double(InvoicePDF.pageSize.width - 2 * InvoicePDF.margin)
        for name in ["fa3-full", "fa3-eur"] {
            let layout = try XCTUnwrap(InvoicePDF.layout(for: document(name)))
            XCTAssertNotNil(layout.breaks, name)
            print("widest block of \(name): \(layout.widestBlock) pt of \(limit)")
        }
        let thirteen = try vatDocument("9999999999999999.99", thirteenRows: true)
        XCTAssertEqual(thirteen.vatRows.count, 13)
        let layout = try XCTUnwrap(InvoicePDF.layout(for: thirteen))
        print("widest block of the 13-row VAT table: \(layout.widestBlock) pt of \(limit)")
        var vatWidth: CGFloat = 0
        let renderer = ImageRenderer(content: InvoiceBlockView(document: thirteen, block: .vat))
        renderer.proposedSize = ProposedViewSize(width: 10, height: nil)
        renderer.render { size, _ in vatWidth = size.width }
        let natural = Double(vatWidth * InvoicePDF.scale)
        print("13-row VAT table: \(natural) pt wide, \(limit - natural) pt from the right margin")
        XCTAssertLessThanOrEqual(natural, limit)
        XCTAssertNotNil(layout.breaks)
        XCTAssertNoThrow(try InvoicePDF.make(thirteen))
    }

    func testEveryPageFitsItsBudget() throws {
        for document in [try document("fa3-full"), try fiveHundredLines()] {
            let layout = try XCTUnwrap(InvoicePDF.layout(for: document))
            let pages = try XCTUnwrap(layout.breaks).pages.count
            for page in 0..<pages {
                let drawn = height(of: InvoicePDF.pageContent(layout, page: page)) * InvoicePDF.scale
                XCTAssertLessThanOrEqual(drawn, InvoicePDF.pageHeight + 0.5, "page \(page + 1)")
            }
        }
    }

    // The shared temporary directory is written by other processes, so a before/after listing of it is not deterministic.
    // The maker's only output is the in-memory consumer: pin that in its source and in the bytes it returns.
    func testMakingAPdfWritesNoFiles() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/InvoicePDF.swift")
        let text = try String(contentsOf: source, encoding: .utf8)
        XCTAssertTrue(text.contains("CGDataConsumer(data: data)"))
        for forbidden in [
            "write(", "FileManager", "URL(fileURLWithPath", "NSTemporaryDirectory", "temporaryDirectory", "CGDataConsumer(url",
            "CGContext(url", "CGPDFContext",
        ] {
            XCTAssertFalse(text.contains(forbidden), forbidden)
        }
        let made = try InvoicePDF.make(document("fa3-full"))
        XCTAssertEqual(made.prefix(5), Data("%PDF-".utf8))
    }

    func testRenderPdfPages() throws {
        guard let directory = ProcessInfo.processInfo.environment["SETTINGS_RENDER_DIR"] else {
            throw XCTSkip("set TEST_RUNNER_SETTINGS_RENDER_DIR to render PDFs")
        }
        for (name, document) in [("full", try document("fa3-full")), ("hostile", try hostile()), ("500-lines", try fiveHundredLines())] {
            let data = try InvoicePDF.make(document)
            try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("pdf-\(name).pdf"))
            let made = try pdf(data)
            for index in Set([0, made.pageCount - 1]) {
                let png = try XCTUnwrap(bitmap(try XCTUnwrap(made.page(at: index)), scale: 2).representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("pdf-\(name)-page-\(index + 1).png"))
            }
        }
    }

    func testRenderSectionPdfPages() throws {
        guard let directory = ProcessInfo.processInfo.environment["SETTINGS_RENDER_DIR"] else {
            throw XCTSkip("set TEST_RUNNER_SETTINGS_RENDER_DIR to render PDFs")
        }
        func write(_ document: InvoiceDocument, _ name: String, pages wanted: (PDFDocument) -> [Int]) throws {
            let made = try pdf(InvoicePDF.make(document))
            for index in wanted(made) {
                let png = try XCTUnwrap(bitmap(try XCTUnwrap(made.page(at: index)), scale: 2).representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("pdf-\(name)-page-\(index + 1).png"))
            }
        }
        let kor = try repeating("fa3-kor", tag: "DaneFaKorygowanej", count: 30) {
            $0.replacingOccurrences(of: "FV/2026/12/0101", with: "FV/2026/12/\(1000 + $1)")
        }
        try write(kor, "kor30") { [1, $0.pageCount - 1] }
        let issuer = try repeating("fa3-full", tag: "DodatkowyOpis", count: 50) {
            $0.replacingOccurrences(of: "Numer seryjny", with: "Opis numer \($1)")
        }
        try write(issuer, "issuer50") { Array(1..<$0.pageCount) }
        let url = try XCTUnwrap(URL(string: "https://qr-test.ksef.mf.gov.pl/invoice/1234567890/10-12-2026/AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-AbCdE"))
        try write(document(xml: fixture("fa3-full"), viewUrl: url), "full-link") { made in
            [(0..<made.pageCount).first { made.page(at: $0)?.string?.contains("Link weryfikacyjny") == true } ?? 0]
        }
    }

    // MARK: save and print

    func testTheAlertTextsArePinned() {
        let write = InvoicePDF.alertText(for: CocoaError(.fileWriteNoPermission))
        XCTAssertEqual(write.title, "Nie można zapisać PDF")
        XCTAssertEqual(write.detail, CocoaError(.fileWriteNoPermission).localizedDescription)
        let tooTall = InvoicePDF.alertText(for: InvoicePDF.Failure.doesNotFit)
        XCTAssertEqual(tooTall.title, "Nie można przygotować PDF: część faktury nie mieści się na stronie.")
        XCTAssertNil(tooTall.detail)
        XCTAssertEqual(InvoicePDF.printJobTitle(ksefNumber: number), "Faktura " + number)
    }

    // The sample documents above have no view URL, so their pages show no verification row; with one, the row is plain text.
    func testTheVerificationLinkIsPlainTextInThePdf() throws {
        let url = try XCTUnwrap(URL(string: "https://qr-test.ksef.mf.gov.pl/invoice/1234567890/10-12-2026/AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-AbCdE"))
        let without = try pdf(InvoicePDF.make(document("fa3-full")))
        XCTAssertFalse(strings(without).joined().contains("Link weryfikacyjny"))
        let made = try pdf(InvoicePDF.make(document(xml: fixture("fa3-full"), viewUrl: url)))
        let text = strings(made).joined()
        XCTAssertTrue(text.contains("Link weryfikacyjny"), text)
        XCTAssertTrue(text.contains("qr-test.ksef.mf.gov.pl"), text)
        for index in 0..<made.pageCount { XCTAssertTrue(made.page(at: index)?.annotations.isEmpty == true) }
    }

    // The time the main thread is held is printed for the report, not asserted: it depends on the machine's load.
    func testLongInvoicesPaginate() throws {
        for (count, pages) in [(500, 13), (10_000, 371)] {
            let document = try lines(count)
            let start = ContinuousClock.now
            let made = try pdf(InvoicePDF.make(document))
            let seconds = start.duration(to: .now)
            print("InvoicePDF.make \(count) lines: \(seconds), \(made.pageCount) pages")
            XCTAssertEqual(made.pageCount, pages, "\(count) lines")
        }
    }

    // MARK: spike

    func testImageRendererPdfTextIsExtractable() throws {
        let document = try XCTUnwrap(PDFDocument(data: quartzPdf("Należność ogółem 15\u{00A0}460,15 PLN")))
        let text = try XCTUnwrap(document.page(at: 0)?.string)
        XCTAssertTrue(text.contains("Należność ogółem"), text)
        XCTAssertTrue(text.contains("460,15"), text)
    }

    // A key Quartz adds on another macOS version fails this test; a key missing there does not.
    private let quartzKeys: Set<String> = ["Producer", "CreationDate", "ModDate"]

    func testQuartzDocumentAttributes() throws {
        let document = try XCTUnwrap(PDFDocument(data: quartzPdf("x")))
        let attributes = document.documentAttributes ?? [:]
        let keys = Set(attributes.keys.compactMap { $0 as? String })
        let forbidden: [PDFDocumentAttribute] = [.titleAttribute, .authorAttribute, .subjectAttribute, .keywordsAttribute, .creatorAttribute]
        for key in forbidden { XCTAssertFalse(keys.contains(key.rawValue), key.rawValue) }
        XCTAssertTrue(keys.isSubset(of: quartzKeys), "\(keys.subtracting(quartzKeys).sorted())")
    }
}
