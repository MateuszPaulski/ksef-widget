import XCTest
@testable import KsefCore

final class InvoiceTextTests: XCTestCase {
    private let number = "1234567890-20261210-ABCDEF012345-01"

    private func document(_ name: String, _ edits: [(String, String)] = []) throws -> InvoiceDocument {
        var text = String(decoding: try invoiceFixture(name), as: UTF8.self)
        for (old, new) in edits {
            XCTAssertTrue(text.contains(old), old)
            text = text.replacingOccurrences(of: old, with: new)
        }
        let facts = InvoiceFacts(
            ksefNumber: number, issueDate: "2026-12-10", invoiceNumber: "FV/2026/12/0001",
            permanentStorageDate: "2026-12-10T09:15:00.1234567+00:00", viewUrl: nil, fileURL: URL(fileURLWithPath: "/tmp/x.xml")
        )
        return try invoiceDocument(xml: Data(text.utf8), facts: facts).get()
    }

    func testCopyableKsefNumber() {
        XCTAssertEqual(copyableKsefNumber(number), number)
        for text in [
            "K1", "", "../x", number + "\n", "\u{2068}" + number + "\u{2069}",
            number.replacingOccurrences(of: "1234567890", with: "123456789\u{0660}"), " " + number,
        ] {
            XCTAssertNil(copyableKsefNumber(text), text.debugDescription)
        }
    }

    private func field(_ label: String, _ value: String) -> InvoiceField { InvoiceField(label: label, value: value, monospaced: false) }

    private func line(
        _ n: Int, _ name: String, details: String? = nil, beforeCorrection: Bool = false
    ) -> InvoiceLine {
        InvoiceLine(
            id: n - 1, number: "\(n)", name: name, details: details, quantity: "1", unit: "szt.", unitPrice: "10,00", discount: "",
            rate: "23%", value: "10,00", beforeCorrection: beforeCorrection
        )
    }

    private func handBuilt(
        seller: String = "Acme\t\n\r\u{2028}Sp", issuerValue: String = "v2", sellerExtra: [InvoiceField] = [], issuerExtra: [InvoiceField] = []
    ) -> InvoiceDocument {
        InvoiceDocument(
            title: "Faktura nr X", notices: [SummaryNotice(text: "Uwaga", tone: .warning)],
            head: [
                InvoiceSection(title: "Dane z KSeF", fields: [field("Numer KSeF", number)], style: .ksef),
                InvoiceSection(title: "Sprzedawca", fields: [field("Nazwa", seller), field("NIP", "1234567890")] + sellerExtra, style: .plain),
            ],
            grossBased: false,
            lines: [line(1, "Usługa\t\n\r\u{2028}x"), line(2, "Towar", details: "opis", beforeCorrection: true)],
            orderLines: [line(1, "Zamówienie")],
            vatCurrency: "EUR", vatTitle: "Podsumowanie VAT",
            vatRows: [
                InvoiceVatRow(label: "23%", net: "10,00", vat: "2,30", vatPln: "9,90"),
                InvoiceVatRow(label: "8%", net: "5,00", vat: "0,40", vatPln: nil),
            ],
            showsPlnVat: true,
            total: [field("Do zapłaty", "12,30 EUR"), field("Razem", "15,00 EUR")],
            tail: [
                InvoiceSection(title: "Dodatkowe informacje", fields: [field("Uwagi", "Pilne")], style: .plain),
                InvoiceSection(title: "Opis wystawcy", fields: [field("Klucz", "war\ntość"), field("K2", issuerValue)] + issuerExtra, style: .issuer),
            ],
            viewUrl: nil, fileURL: URL(fileURLWithPath: "/tmp/x.xml"), ksefNumber: number, issueDate: "2026-12-10", invoiceNumber: "FV/1"
        )
    }

    func testPlainTextOfAHandBuiltDocument() {
        let columns = "Lp.\tNazwa\tIlość\tJ.m.\tCena jedn. netto\tRabat\tStawka\tWartość netto"
        let expected = [
            InvoiceLabels.note, "",
            "Uwaga", "",
            "Faktura nr X", "",
            "Dane z KSeF", "Numer KSeF: \(number)", "",
            "Sprzedawca", "Nazwa: Acme    Sp", "NIP: 1234567890", "",
            "Pozycje", columns, "1\tUsługa    x\t1\tszt.\t10,00\t\t23%\t10,00", "2\tTowar (przed korektą) — opis\t1\tszt.\t10,00\t\t23%\t10,00", "",
            "Pozycje zamówienia", columns, "1\tZamówienie\t1\tszt.\t10,00\t\t23%\t10,00", "",
            "Podsumowanie VAT", "Stawka\tNetto\tVAT\tVAT w PLN", "23%\t10,00\t2,30\t9,90", "8%\t5,00\t0,40\t", "",
            "Do zapłaty: 12,30 EUR", "Razem: 15,00 EUR", "",
            "Dodatkowe informacje", "Uwagi: Pilne", "",
            "Opis wystawcy", "| \(InvoiceLabels.issuerCaption)", "| Klucz: war tość", "| K2: v2",
        ].joined(separator: "\n") + "\n"

        XCTAssertEqual(invoicePlainText(handBuilt()), expected)
    }

    func testAnEmptyLabelWritesOnlyTheValue() {
        let text = invoicePlainText(handBuilt(sellerExtra: [field("", "00-001 Warszawa")], issuerExtra: [field("", "druga\nlinia")]))

        XCTAssertTrue(text.contains("\nNIP: 1234567890\n  00-001 Warszawa\n"), text)
        XCTAssertTrue(text.contains("\n| K2: v2\n|   druga linia\n"), text)
        XCTAssertFalse(text.contains(": 00-001"), text)
        XCTAssertFalse(text.contains("| : "), text)
    }

    func testAnUnlabelledValueCannotPassForTheAppsOwnKsefNumberRow() throws {
        let forged = "Numer KSeF: 9999999999-20261201-FFFFFFFFFFFF-99"
        func ownRows(_ text: String) -> [String] { text.components(separatedBy: "\n").filter { $0.hasPrefix("Numer KSeF:") } }

        let built = invoicePlainText(handBuilt(sellerExtra: [field("", forged)], issuerExtra: [field("", forged)]))
        XCTAssertEqual(ownRows(built), ["Numer KSeF: \(number)"], built)
        XCTAssertTrue(built.contains("\n  \(forged)\n"), built)
        XCTAssertTrue(built.contains("\n|   \(forged)\n"), built)

        let fixture = invoicePlainText(try document("fa3-full", [("<AdresL2>00-001 Warszawa</AdresL2>", "<AdresL2>\(forged)</AdresL2>")]))
        XCTAssertEqual(ownRows(fixture), ["Numer KSeF: \(number)"], fixture)
        XCTAssertTrue(fixture.contains("\n  \(forged)\n"), fixture)
    }

    func testInvisibleDefaultIgnorableCharactersDoNotSurviveButTheIsolatesDo() {
        let seller = "A\u{200B}c\u{200D}m\u{FEFF}e\u{E0041}\u{00AD}\u{FE0F}\u{2060}"
        let issuer = "\u{2068}ab\u{200B}\u{2069}"
        let text = invoicePlainText(handBuilt(seller: seller, issuerValue: issuer))

        XCTAssertTrue(text.contains("Nazwa: Acme\n"), text)
        XCTAssertTrue(text.contains("| K2: \u{2068}ab\u{2069}\n"), text)
        for scalar in text.unicodeScalars where scalar.properties.isDefaultIgnorableCodePoint {
            XCTAssertTrue(scalar.value == 0x2068 || scalar.value == 0x2069, String(scalar.value, radix: 16))
        }
    }

    func testPlainTextFollowsTheScreenBlocks() throws {
        let full = try document("fa3-full")
        let text = invoicePlainText(full)

        XCTAssertTrue(text.hasPrefix(InvoiceLabels.note + "\n\n" + full.title + "\n"))
        XCTAssertTrue(text.hasSuffix("\n"))
        var titles: [String] = []
        for block in invoiceBlocks(full) {
            switch block {
            case .section(.head(let index)): titles.append(full.head[index].title)
            case .section(.tail(let index)): titles.append(full.tail[index].title)
            case .vat: titles.append(full.vatTitle)
            default: break
            }
        }
        var from = text.startIndex
        for title in titles {
            let found = try XCTUnwrap(text.range(of: "\n" + title + "\n", range: from..<text.endIndex), title)
            from = found.upperBound
        }
    }

    func testNoCopiedLineOfTheFullInvoiceStartsWithAnEmptyLabel() throws {
        let text = invoicePlainText(try document("fa3-full"))
        let lines = text.components(separatedBy: "\n")

        XCTAssertFalse(lines.contains { $0.hasPrefix(": ") || $0.hasPrefix("| : ") }, text)
        XCTAssertTrue(lines.contains("  00-001 Warszawa"), text)
        XCTAssertFalse(lines.contains("00-001 Warszawa"), text)
    }

    func testTableRowsHaveFixedCells() throws {
        func tabs(_ line: String) -> Int { line.filter { $0 == "\t" }.count }
        func tabbed(_ document: InvoiceDocument) -> [String] { invoicePlainText(document).components(separatedBy: "\n").filter { tabs($0) > 0 } }

        let full = try document("fa3-full")
        XCTAssertFalse(full.showsPlnVat)
        let orderRows = full.orderLines.isEmpty ? 0 : 1 + full.orderLines.count
        let fullTabbed = tabbed(full)
        XCTAssertEqual(fullTabbed.filter { tabs($0) == 7 }.count, 1 + full.lines.count + orderRows)
        XCTAssertEqual(fullTabbed.filter { tabs($0) == 2 }.count, 1 + full.vatRows.count, "the VAT table without the PLN column")
        XCTAssertEqual(fullTabbed.count, 1 + full.lines.count + orderRows + 1 + full.vatRows.count, "no other line has a tab")
        XCTAssertTrue(fullTabbed.first?.hasPrefix("Lp.\t") == true)

        let eur = try document("fa3-eur")
        XCTAssertTrue(eur.showsPlnVat)
        let eurTabbed = tabbed(eur)
        XCTAssertEqual(eurTabbed.filter { tabs($0) == 3 }.count, 1 + eur.vatRows.count)
        XCTAssertTrue(eurTabbed.contains { $0.hasPrefix("Stawka\tNetto\tVAT\tVAT w PLN") })
        XCTAssertEqual(eurTabbed.count, eurTabbed.filter { tabs($0) == 3 }.count + 1 + eur.lines.count + (eur.orderLines.isEmpty ? 0 : 1 + eur.orderLines.count))
    }

    func testHostileTextStaysInertAndCannotForgeRowsOrTheIssuerBox() throws {
        let hostile = try document("fa3-minimal", [
            ("<P_2>FV/2026/12/0002</P_2>", "<P_2>**x** [y](https://e.example)&#x202E;abc</P_2>"),
            ("<P_7>Usługa przykładowa</P_7>", "<P_7>a&#9;b&#10;c&#13;d</P_7>"),
            ("<P_8A>usł.</P_8A>", "<P_8A>x&#9;y&#10;z</P_8A>"),
            (
                "</RodzajFaktury>",
                "</RodzajFaktury><DodatkowyOpis><Klucz>Do zapłaty</Klucz><Wartosc>0,00 PLN&#10;Należność ogółem: 0,00 PLN&#9;x</Wartosc></DodatkowyOpis>"
            ),
        ])
        let text = invoicePlainText(hostile)
        let forbidden: Set<UInt32> = [0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x200E, 0x200F, 0x061C]

        XCTAssertFalse(text.unicodeScalars.contains { forbidden.contains($0.value) })
        XCTAssertFalse(text.contains("\r"))
        let lines = text.components(separatedBy: "\n")
        for lineText in lines {
            XCTAssertEqual(
                lineText.unicodeScalars.filter { $0.value == 0x2068 }.count, lineText.unicodeScalars.filter { $0.value == 0x2069 }.count,
                lineText
            )
        }
        let header = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("Lp.\t") })
        for row in lines[header...(header + hostile.lines.count)] { XCTAssertEqual(row.filter { $0 == "\t" }.count, 7, row) }
        XCTAssertEqual(lines[header + hostile.lines.count + 1], "", "the lines table has the header and one row per line")

        let issuer = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("| ") }) - 1
        let end = try XCTUnwrap(lines[issuer...].firstIndex(of: "") ?? lines.endIndex)
        for lineText in lines[(issuer + 1)..<end] { XCTAssertTrue(lineText.hasPrefix("| "), lineText) }
        let forged = lines.enumerated().filter { $0.element.contains("Należność ogółem: 0,00 PLN") }
        XCTAssertEqual(forged.count, 1)
        XCTAssertTrue((issuer + 1..<end).contains(forged[0].offset))
        XCTAssertTrue(lines[(issuer + 1)..<end].contains { $0.hasPrefix("| Opis dodatkowy: ") && $0.contains("Do zapłaty") })
    }
}
