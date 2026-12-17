import XCTest
@testable import KsefCore

final class InvoiceXmlTests: XCTestCase {
    private func bytes(_ text: String) -> Data { Data(text.utf8) }

    private func failure(_ result: Result<XmlNode, InvoiceXmlError>) -> InvoiceXmlError? {
        if case .failure(let error) = result { error } else { nil }
    }

    private func nested(_ depth: Int) -> Data {
        bytes("<Faktura>" + String(repeating: "<a>", count: depth) + String(repeating: "</a>", count: depth) + "</Faktura>")
    }

    func testReadsTheFixtureTree() throws {
        let root = try parseInvoiceXml(invoiceFixture("fa3-vat")).get()

        XCTAssertEqual(root.name, "Faktura")
        XCTAssertEqual(root.namespace, fa3Namespace)
        XCTAssertEqual(root.child("Naglowek")?.child("KodFormularza")?.attributes["kodSystemowy"], "FA (3)")
        XCTAssertEqual(root.child("Fa")?.children("FaWiersz").count, 2)
        XCTAssertEqual(invoiceSchema(root), .verified)
    }

    func testRefusesADoctypeBeforeParsing() throws {
        let secret = try temporaryDirectory().appendingPathComponent("secret.txt")
        let xml = bytes("<?xml version=\"1.0\"?><!DOCTYPE Faktura [<!ENTITY x SYSTEM \"file://\(secret.path)\">]><Faktura>&x;</Faktura>")

        XCTAssertEqual(checkInvoiceBytes(xml), .doctype)
        XCTAssertEqual(failure(parseInvoiceXml(xml)), .doctype)
        XCTAssertEqual(
            InvoiceXmlError.doctype.text, "Plik faktury zawiera deklarację DOCTYPE — podgląd wyłączony ze względów bezpieczeństwa."
        )
    }

    func testTheParserNeverReadsAnExternalEntity() throws {
        let secret = try temporaryDirectory().appendingPathComponent("secret.txt")
        try Data("SEKRET-123".utf8).write(to: secret)
        let xml = bytes("<?xml version=\"1.0\"?><!DOCTYPE Faktura [<!ENTITY x SYSTEM \"file://\(secret.path)\">]><Faktura>&x;</Faktura>")

        let result = parseTree(xml)

        // Observed: the parser reports no callback for an external entity declaration and drops the reference, so the
        // result is a tree with no text. The byte pre-check is what refuses the document.
        if case .success(let root) = result { XCTAssertEqual(root.text, "") }
        XCTAssertFalse(String(describing: result).contains("SEKRET-123"))
    }

    func testTheParserAbortsOnAnInternalEntity() {
        var entities = "<!ENTITY lol0 \"lol\">"
        for level in 1...9 {
            entities += "<!ENTITY lol\(level) \"" + String(repeating: "&lol\(level - 1);", count: 10) + "\">"
        }
        let xml = bytes("<?xml version=\"1.0\"?><!DOCTYPE lolz [\(entities)]><lolz>&lol9;</lolz>")
        let started = Date()

        let result = parseTree(xml)

        XCTAssertEqual(failure(result), .doctype)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testRefusesAnExternalDtd() throws {
        let directory = try temporaryDirectory()
        let dtd = directory.appendingPathComponent("x.dtd")
        try Data("<!ENTITY x \"SEKRET-123\">".utf8).write(to: dtd)
        let xml = bytes("<!DOCTYPE Faktura SYSTEM \"file://\(dtd.path)\"><Faktura>&x;</Faktura>")

        XCTAssertEqual(checkInvoiceBytes(xml), .doctype)
        XCTAssertEqual(failure(parseInvoiceXml(xml)), .doctype)
        XCTAssertFalse(String(describing: parseTree(xml)).contains("SEKRET-123"))
    }

    func testRefusesNonUtf8() {
        let utf16 = Data([0xFF, 0xFE]) + (("<Faktura/>").data(using: .utf16LittleEndian) ?? Data())
        let latin2 = bytes("<?xml version=\"1.0\" encoding=\"ISO-8859-2\"?><Faktura/>")
        let invalid = Data([0x3C, 0x61, 0xFF, 0x3E])
        for xml in [utf16, latin2, invalid] {
            XCTAssertEqual(checkInvoiceBytes(xml), .encoding)
            XCTAssertEqual(failure(parseInvoiceXml(xml)), .encoding)
        }
        XCTAssertEqual(InvoiceXmlError.encoding.text, "Plik faktury nie jest zapisany w UTF-8 — podgląd wyłączony.")
    }

    func testRefusesUtf16WithoutABom() throws {
        let dtd = try temporaryDirectory().appendingPathComponent("x.dtd")
        let documents = [
            "<?xml version=\"1.0\"?><!DOCTYPE Faktura SYSTEM \"file://\(dtd.path)\"><Faktura>&x;</Faktura>",
            "<Faktura><P_2>FV/1</P_2></Faktura>",
        ]
        for text in documents {
            for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
                let xml = try XCTUnwrap(text.data(using: encoding))
                XCTAssertNotNil(String(data: xml, encoding: .utf8), "valid UTF-8 by accident")
                XCTAssertEqual(checkInvoiceBytes(xml), .encoding, "\(encoding.rawValue)")
                XCTAssertEqual(failure(parseInvoiceXml(xml)), .encoding, "\(encoding.rawValue)")
            }
        }
    }

    func testRefusesANulByte() {
        var xml = bytes("<Faktura><P_2>FV")
        xml.append(0)
        xml.append(bytes("/1</P_2></Faktura>"))

        XCTAssertEqual(checkInvoiceBytes(xml), .encoding)
        XCTAssertEqual(failure(parseInvoiceXml(xml)), .encoding)
    }

    func testAllowsAUtf8BomAndADeclaredUtf8() throws {
        let withBom = Data([0xEF, 0xBB, 0xBF]) + (try invoiceFixture("fa3-minimal"))
        XCTAssertNil(failure(parseInvoiceXml(withBom)))
        XCTAssertNil(failure(parseInvoiceXml(bytes("<?xml version=\"1.0\" encoding=\"utf-8\"?><Faktura/>"))))
    }

    func testADoctypeInACommentIsRefused() {
        XCTAssertEqual(checkInvoiceBytes(bytes("<Faktura><!-- <!DOCTYPE x> --></Faktura>")), .doctype)
    }

    func testRefusesDeepNesting() {
        XCTAssertNil(failure(parseInvoiceXml(nested(31))))
        XCTAssertEqual(failure(parseInvoiceXml(nested(32))), .complexity)
        XCTAssertEqual(InvoiceXmlError.complexity.text, "Plik faktury ma zbyt złożoną budowę do podglądu.")
    }

    func testRefusesTooManyElements() {
        func document(_ count: Int) -> Data { bytes("<Faktura>" + String(repeating: "<x/>", count: count) + "</Faktura>") }
        XCTAssertNil(failure(parseInvoiceXml(document(199_999))))
        XCTAssertEqual(failure(parseInvoiceXml(document(200_000))), .complexity)
    }

    func testRefusesTooManyLines() {
        func invoice(_ count: Int) -> Data { bytes("<Faktura><Fa>" + String(repeating: "<FaWiersz/>", count: count) + "</Fa></Faktura>") }
        func order(_ count: Int) -> Data {
            bytes("<Faktura><Zamowienie>" + String(repeating: "<ZamowienieWiersz/>", count: count) + "</Zamowienie></Faktura>")
        }
        XCTAssertNil(failure(parseInvoiceXml(invoice(10_000))))
        XCTAssertEqual(failure(parseInvoiceXml(invoice(10_001))), .complexity)
        XCTAssertNil(failure(parseInvoiceXml(order(10_000))))
        XCTAssertEqual(failure(parseInvoiceXml(order(10_001))), .complexity)
    }

    func testCutsAHugeTextNode() throws {
        let root = try parseInvoiceXml(bytes("<Faktura><P_7>" + String(repeating: "a", count: 50_000) + "</P_7></Faktura>")).get()

        let node = try XCTUnwrap(root.child("P_7"))
        XCTAssertEqual(node.text.unicodeScalars.count, 20_000)
        XCTAssertTrue(node.textTruncated)
        XCTAssertFalse(root.textTruncated)
    }

    func testReportsLineAndColumnOfMalformedXml() throws {
        let error = try XCTUnwrap(failure(parseInvoiceXml(bytes("<Faktura>\n<Fa>\n</Faktura>"))))

        guard case .malformed(let line, _) = error else { return XCTFail("\(error)") }
        XCTAssertEqual(line, 3)
        XCTAssertTrue(error.text.hasPrefix("Nie można odczytać pliku XML faktury (wiersz 3, kolumna "))
        XCTAssertTrue(error.text.hasSuffix(")."))
    }

    func testDispatch() throws {
        let minimal = try invoiceFixture("fa3-minimal")
        XCTAssertEqual(invoiceSchema(try parseInvoiceXml(minimal).get()), .verified)

        let older = String(decoding: minimal, as: UTF8.self)
            .replacingOccurrences(of: fa3Namespace, with: "http://crd.gov.pl/wzor/2023/06/29/12648/")
            .replacingOccurrences(of: "FA (3)", with: "FA (2)")
        let olderRoot = try parseInvoiceXml(bytes(older)).get()
        XCTAssertEqual(invoiceSchema(olderRoot), .otherVersion("FA (2)"))
        XCTAssertNotNil(olderRoot.child("Naglowek"))

        let fourth = String(decoding: minimal, as: UTF8.self).replacingOccurrences(of: "FA (3)", with: "FA (4)")
        XCTAssertEqual(invoiceSchema(try parseInvoiceXml(bytes(fourth)).get()), .otherVersion("FA (4)"))

        let bare = try parseInvoiceXml(bytes("<Faktura xmlns=\"\(fa3Namespace)\"><Naglowek/></Faktura>")).get()
        XCTAssertEqual(invoiceSchema(bare), .otherVersion(nil))

        let ubl = try parseInvoiceXml(bytes("<Invoice xmlns=\"urn:oasis:names:specification:ubl:schema:xsd:Invoice-2\"/>")).get()
        XCTAssertEqual(invoiceSchema(ubl), .unsupported("Invoice"))
    }
}
