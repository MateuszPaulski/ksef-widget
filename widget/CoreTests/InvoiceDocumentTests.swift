import XCTest
@testable import KsefCore

private func F(_ label: String, _ value: String) -> InvoiceField { InvoiceField(label: label, value: value, monospaced: false) }
private func M(_ label: String, _ value: String) -> InvoiceField { InvoiceField(label: label, value: value, monospaced: true) }
private func S(_ title: String, _ fields: [InvoiceField], style: InvoiceSectionStyle = .plain) -> InvoiceSection {
    InvoiceSection(title: title, fields: fields, style: style)
}

private struct Row: Equatable {
    let number, name: String
    let details: String?
    let quantity, unit, unitPrice, discount, rate, value: String
}

private func row(
    _ number: String, _ name: String, _ details: String?, _ quantity: String, _ unit: String, _ unitPrice: String,
    _ discount: String, _ rate: String, _ value: String
) -> Row {
    Row(number: number, name: name, details: details, quantity: quantity, unit: unit, unitPrice: unitPrice, discount: discount, rate: rate, value: value)
}

private func rows(_ lines: [InvoiceLine]) -> [Row] {
    lines.map { row($0.number, $0.name, $0.details, $0.quantity, $0.unit, $0.unitPrice, $0.discount, $0.rate, $0.value) }
}

private func vat(_ label: String, _ net: String, _ vat: String, _ pln: String? = nil) -> InvoiceVatRow {
    InvoiceVatRow(label: label, net: net, vat: vat, vatPln: pln)
}

private let ksefNumber = "1234567890-20261210-ABCDEF012345-01"
private let ksefSection = S("Dane z KSeF", [
    F("Numer KSeF", ksefNumber), F("Przyjęta w KSeF", "10.12.2026 10:15"), F("Zgodność", "plik zgodny ze skrótem zapisanym przy pobraniu (SHA-256)"),
], style: .ksef)
private let schemaSection = S("Dane techniczne", [F("Schemat", "FA (3)"), F("Wytworzono", "10.12.2026 09:30")])
private let namespaceFa3 = "http://crd.gov.pl/wzor/2025/06/25/13775/"

final class InvoiceDocumentTests: XCTestCase {
    private func fixtureText(_ name: String) throws -> String {
        String(decoding: try invoiceFixture(name), as: UTF8.self)
    }

    private func build(text: String) throws -> InvoiceDocument {
        let root = try parseInvoiceXml(Data(text.utf8)).get()
        let fa = try XCTUnwrap(root.child("Fa"))
        let facts = InvoiceFacts(
            ksefNumber: ksefNumber, issueDate: fa.child("P_1")?.text ?? "", invoiceNumber: fa.child("P_2")?.text ?? "",
            permanentStorageDate: "2026-12-10T09:15:00.1234567+00:00", viewUrl: nil, fileURL: URL(fileURLWithPath: "/tmp/x.xml")
        )
        return buildInvoiceDocument(root, schema: invoiceSchema(root), facts: facts)
    }

    private func build(_ name: String, _ edits: [(String, String)] = []) throws -> InvoiceDocument {
        var text = try fixtureText(name)
        for (old, new) in edits {
            XCTAssertTrue(text.contains(old), old)
            text = text.replacingOccurrences(of: old, with: new)
        }
        return try build(text: text)
    }

    private func section(_ document: InvoiceDocument, _ title: String, _ index: Int = 0) throws -> InvoiceSection {
        try XCTUnwrap((document.head + document.tail).filter { $0.title == title }[safe: index], title)
    }

    func testFullFixture() throws {
        let document = try build("fa3-full")
        XCTAssertEqual(document.title, "Faktura nr " + iso("FV/2026/12/0001"))
        XCTAssertEqual(document.notices, [])
        XCTAssertEqual(
            document.head.map(\.title), ["Dane z KSeF", "Daty", "Sprzedawca", "Nabywca", "Podmiot trzeci", "Podmiot trzeci"]
        )
        XCTAssertEqual(document.head[0], ksefSection)
        XCTAssertEqual(document.head[0].style, .ksef)
        XCTAssertEqual(document.head[1], S("Daty", [
            F("Data wystawienia", "10.12.2026"), F("Miejsce wystawienia", "Warszawa"), F("Okres", "01.11.2026 – 30.11.2026"),
            F("Dokumenty WZ", iso("WZ/2026/12/0007") + ", " + iso("WZ/2026/12/0008")),
        ]))
        XCTAssertEqual(document.head[2], S("Sprzedawca", [
            F("Nazwa", "Dostawca Przykładowy Sp. z o.o."), F("NIP", "PL1234567890"), F("EORI", "PL123456789000000"),
            F("Adres", "ul. Przykładowa 1"), F("", "00-001 Warszawa"),
            F("Adres korespondencyjny", "skr. pocztowa 10"), F("", "00-002 Warszawa"),
            F("E-mail", "faktury@dostawca.example"), F("Telefon", "+48000000001"), F("E-mail", "biuro@dostawca.example"),
            F("Status", "w likwidacji"),
        ]))
        XCTAssertEqual(document.head[3], S("Nabywca", [
            F("Nazwa", "Nabywca Przykładowy"), F("NIP", "2234567890"),
            F("Adres", "ul. Testowa 2"), F("", "00-003 Warszawa"),
            F("E-mail", "nabywca@nabywca.example"), F("Telefon", "+48000000002"),
            F("Numer klienta", "KL-0042"),
        ]))
        XCTAssertEqual(document.head[4], S("Podmiot trzeci", [
            F("Nazwa", "Współnabywca Przykładowy"), F("NIP", "5555555550"),
            F("Adres", "ul. Testowa 3"), F("", "00-004 Warszawa"),
            F("Rola", "Dodatkowy nabywca"), F("Udział", "25%"),
        ]))
        XCTAssertEqual(document.head[5], S("Podmiot trzeci", [
            F("Nazwa", "Oddział Przykładowy"), F("Identyfikator wewnętrzny", "7777777770-00001"), F("Rola", "Pełnomocnik do odbioru"),
        ]))

        XCTAssertFalse(document.grossBased)
        XCTAssertEqual(rows(document.lines), [
            row(
                "1", "Abonament serwisowy — listopad", "Indeks " + iso("SRV-01") + " · PKWiU " + iso("62.02.30.0") + " · " + iso("GTU_12"),
                "1", "usł.", "1000,00", "", "23%", "1000,00"
            ),
            row("2", "Wsparcie techniczne", nil, "2,5", "godz.", "120,00", "20,00", "23%", "280,00"),
            row("3", "Transport drogowy", nil, "12\u{00A0}345,6", "km", "1,00", "", "8%", "12\u{00A0}345,60"),
            row("4", "Podręcznik techniczny", "GTIN " + iso("00000000000017") + " · CN " + iso("4901 99 00"), "1", "szt.", "50,00", "", "5%", "50,00"),
            row("5", "Szkolenie zawodowe", nil, "1", "usł.", "400,00", "", "zw", "400,00"),
            row("6", "Usługa wykonana za granicą", nil, "1", "usł.", "100,00", "", "np I", "100,00"),
        ])
        XCTAssertTrue(document.lines.allSatisfy { !$0.beforeCorrection })
        XCTAssertEqual(document.orderLines, [])
        XCTAssertEqual(document.vatCurrency, "PLN")
        XCTAssertFalse(document.showsPlnVat)
        XCTAssertEqual(document.vatRows, [
            vat("23% lub 22%", "1280,00", "294,40"),
            vat("8% lub 7%", "12\u{00A0}345,60", "987,65"),
            vat("5%", "50,00", "2,50"),
            vat("zwolnione", "400,00", ""),
            vat("poza krajem", "100,00", ""),
        ])
        XCTAssertEqual(document.total, [
            F("Należność ogółem", "15\u{00A0}460,15 PLN"), F("Suma odliczeń", "60,15 PLN"), F("Do zapłaty", "15\u{00A0}400,00 PLN"),
        ])

        XCTAssertEqual(
            document.tail.map(\.title),
            ["Adnotacje", "Płatność", "Warunki transakcji", "Informacje od wystawcy faktury", "Rejestry", "Dane techniczne"]
        )
        XCTAssertEqual(document.tail[3].style, .issuer)
        XCTAssertEqual(document.tail[0].fields, [
            F("", "mechanizm podzielonej płatności"), F("", "zwolnienie z VAT"), F("", "powiązania między nabywcą a dostawcą"),
        ])
        XCTAssertEqual(document.tail[1].fields, [
            F("Forma płatności", "przelew"),
            F("Termin płatności", "24.12.2026"),
            F("Termin płatności", iso("14") + " " + iso("dni") + " " + iso("od doręczenia faktury")),
            F("Zapłacono", "w części"),
            F("Zapłata częściowa", "5000,00 PLN, 05.12.2026, przelew"),
            M("Rachunek", "PL00 1234 5678 9012 3456 7890 1234"), F("SWIFT", "TESTPLPW"), F("Bank", "Bank Przykładowy S.A."),
            F("Opis rachunku", "Rachunek główny"),
            M("Rachunek faktora", "PL00 9876 5432 1098 7654 3210 9876"), F("Bank", "Faktor Przykładowy S.A."),
            F("Skonto", iso("zapłata w ciągu 7 dni") + "; " + iso("2%")),
            F("Link do płatności (nieaktywny)", "https://platnosci.example/zaplac?IPKSeF=123abcDEF4567"),
            F("Identyfikator płatności KSeF", "123abcDEF4567"),
        ])
        XCTAssertEqual(document.tail[2].fields, [
            F("Umowa", iso("UM/2026/014") + " z 15.01.2026"),
            F("Zamówienie", iso("ZAM/2026/0099") + " z 02.11.2026"),
            F("Numery partii towaru", "PARTIA-7"),
            F("Warunki dostawy", "DAP Warszawa"),
        ])
        XCTAssertEqual(document.tail[3].fields, [
            F("Opis dodatkowy", iso("Numer seryjny") + " (poz. " + iso("1") + "): " + iso("SN-0001")),
            F("Opis dodatkowy", iso("Uwagi") + ": " + iso("Dostawa w godzinach 8–16")),
            F("Podstawa zwolnienia (przepis ustawy)", "art. 43 ust. 1 pkt 29 lit. c ustawy"),
            F("Odliczenie", "60,15 PLN — " + iso("Nadpłata z faktury FV/2026/11/0007")),
            F("Stopka", "Dziękujemy za współpracę."), F("Stopka", "Reklamacje: reklamacje@dostawca.example"),
        ])
        XCTAssertEqual(document.tail[4].fields, [
            F("Pełna nazwa", "Dostawca Przykładowy Spółka z ograniczoną odpowiedzialnością"),
            F("KRS", "0000000000"), F("REGON", "000000000"), F("BDO", "000000000"),
        ])
        XCTAssertEqual(document.tail[5].fields, [
            F("Schemat", "FA (3)"), F("Wytworzono", "10.12.2026 09:30"), F("Program wystawcy", "Program Przykładowy 1.0"),
        ])
    }

    func testMinimalFixture() throws {
        let document = try build("fa3-minimal")
        XCTAssertEqual(document.notices, [])
        XCTAssertEqual(document.head, [
            ksefSection,
            S("Daty", [F("Data wystawienia", "10.12.2026")]),
            S("Sprzedawca", [
                F("Nazwa", "Dostawca Przykładowy Sp. z o.o."), F("NIP", "1234567890"),
                F("Adres", "ul. Przykładowa 1"), F("", "00-001 Warszawa"),
            ]),
            S("Nabywca", [F("Nazwa", "Nabywca Przykładowy"), F("NIP", "2234567890")]),
        ])
        XCTAssertEqual(rows(document.lines), [row("1", "Usługa przykładowa", nil, "1", "usł.", "100,00", "", "23%", "100,00")])
        XCTAssertEqual(document.vatRows, [vat("23% lub 22%", "100,00", "23,00")])
        XCTAssertEqual(document.total, [F("Należność ogółem", "123,00 PLN")])
        XCTAssertEqual(document.tail, [schemaSection])
    }

    func testVatFixtureMatchesTheMenuAmount() throws {
        let document = try build("fa3-vat")
        XCTAssertEqual(document.title, "Faktura nr " + iso("FV/2026/12/0101"))
        XCTAssertEqual(try section(document, "Sprzedawca"), S("Sprzedawca", [
            F("Nazwa", "Sprzedawca Testowy Sp. z o.o."), F("NIP", "1234567890"),
            F("Adres", "ul. Kwiatowa 1 m. 2"), F("", "00-001 Warszawa"),
        ]))
        XCTAssertEqual(rows(document.lines), [
            row("1", "Usługa testowa A", nil, "", "", "", "", "23%", "18,00"),
            row("2", "Usługa testowa B", nil, "", "", "", "", "23%", "25,60"),
        ])
        XCTAssertEqual(document.vatRows, [vat("23% lub 22%", "43,60", "10,03")])
        XCTAssertEqual(document.total[0], F("Należność ogółem", formatAmount(53.63, "PLN")))
        XCTAssertFalse(document.tail.map(\.title).contains("Adnotacje"))
    }

    func testCorrectionFixture() throws {
        let document = try build("fa3-kor")
        XCTAssertEqual(document.title, "Faktura korygująca nr " + iso("KOR/2026/12/0001"))
        XCTAssertEqual(document.head.last, S("Korekta", [
            F("Faktura korygowana", iso("FV/2026/12/0101") + " z 10.12.2026"),
            F("Numer KSeF faktury korygowanej", "1234567890-20261210-0123456789AB-CD"),
        ]))
        XCTAssertEqual(document.total[0].label, "Kwota korekty")
        XCTAssertEqual(document.total[0].value, formatAmount(-53.63, "PLN"))
        XCTAssertEqual(document.vatRows[0].net + " PLN", formatAmount(-43.6, "PLN"))
        XCTAssertEqual(document.vatRows[0].vat + " PLN", formatAmount(-10.03, "PLN"))
        XCTAssertEqual(document.lines[0].value + " PLN", formatAmount(-18, "PLN"))
    }

    func testEurFixture() throws {
        let document = try build("fa3-eur")
        XCTAssertEqual(document.vatCurrency, "EUR")
        XCTAssertTrue(document.showsPlnVat)
        XCTAssertEqual(document.vatRows, [vat("23% lub 22%", "100,00", "23,00", "98,42")])
        XCTAssertEqual(document.total[0], F("Należność ogółem", "123,00 EUR"))
    }

    func testAdvanceFixture() throws {
        let document = try build("fa3-zal")
        XCTAssertEqual(document.title, "Faktura zaliczkowa nr " + iso("ZAL/2026/12/0003"))
        XCTAssertEqual(try section(document, "Daty"), S("Daty", [
            F("Data wystawienia", "03.12.2026"), F("Data otrzymania zapłaty", "02.12.2026"),
        ]))
        XCTAssertEqual(document.lines, [])
        XCTAssertEqual(rows(document.orderLines), [
            row("1", "Projekt instalacji", "VAT 345,00", "1", "usł.", "1500,00", "", "23%", "1500,00"),
            row("2", "Materiały montażowe", "VAT 115,00", "1", "kpl.", "500,00", "", "23%", "500,00"),
        ])
        XCTAssertEqual(document.vatRows, [vat("23% lub 22%", "1000,00", "230,00")])
        XCTAssertEqual(document.total, [F("Kwota zapłaty", "1230,00 PLN"), F("Wartość zamówienia", "2460,00 PLN")])
        XCTAssertEqual(document.tail.map(\.title), ["Płatność", "Dane techniczne"])
        XCTAssertEqual(document.tail[0].fields, [F("Forma płatności", "przelew"), F("Zapłacono", "tak, 02.12.2026")])
    }

    func testSettlementFixture() throws {
        let document = try build("fa3-roz")
        XCTAssertEqual(document.title, "Faktura rozliczeniowa nr " + iso("FV/2026/12/0004"))
        XCTAssertEqual(try section(document, "Daty"), S("Daty", [
            F("Data wystawienia", "12.12.2026"), F("Data dostawy lub wykonania usługi", "11.12.2026"),
        ]))
        XCTAssertEqual(document.head.last, S("Faktury zaliczkowe", [
            F("Faktura zaliczkowa", "1234567890-20261203-0123456789AB-CD"),
            F("Faktura zaliczkowa", iso("ZAL/2026/11/0001") + " (spoza KSeF)"),
        ]))
        XCTAssertEqual(document.lines.map(\.value), ["1500,00", "500,00"])
        XCTAssertEqual(document.total, [F("Kwota pozostała do zapłaty", "1230,00 PLN")])
    }

    func testGrossFixture() throws {
        let document = try build("fa3-gross")
        XCTAssertTrue(document.grossBased)
        XCTAssertEqual(rows(document.lines), [
            row("1", "Kawa ziarnista 1 kg", nil, "2", "szt.", "61,50", "", "23%", "123,00"),
            row("2", "Herbata liściasta", nil, "1", "szt.", "10,80", "", "8%", "10,80"),
        ])
        XCTAssertEqual(document.vatRows, [vat("23% lub 22%", "100,00", "23,00"), vat("8% lub 7%", "10,00", "0,80")])
        XCTAssertEqual(document.total, [F("Należność ogółem", "133,80 PLN")])
        XCTAssertEqual(try section(document, "Płatność").fields, [F("Forma płatności", "karta"), F("Zapłacono", "tak, 14.12.2026")])
    }

    func testOtherChoicesOfTheSchema() throws {
        let exemption = try build("fa3-minimal", [(
            "<Zwolnienie><P_19N>1</P_19N></Zwolnienie>",
            "<Zwolnienie><P_19>1</P_19><P_19B>art. 132 ust. 1 lit. i dyrektywy</P_19B></Zwolnienie>"
        )])
        XCTAssertEqual(try section(exemption, "Adnotacje").fields, [F("", "zwolnienie z VAT")])
        XCTAssertEqual(
            try section(exemption, "Informacje od wystawcy faktury").fields,
            [F("Podstawa zwolnienia (dyrektywa)", "art. 132 ust. 1 lit. i dyrektywy")]
        )

        let margin = try build("fa3-minimal", [(
            "<PMarzy><P_PMarzyN>1</P_PMarzyN></PMarzy>", "<PMarzy><P_PMarzy>1</P_PMarzy><P_PMarzy_3_1>1</P_PMarzy_3_1></PMarzy>"
        )])
        XCTAssertEqual(try section(margin, "Adnotacje").fields, [F("", "procedura marży — towary używane")])

        let vatUe = try build("fa3-minimal", [("<NIP>2234567890</NIP>", "<KodUE>DE</KodUE><NrVatUE>123456789</NrVatUE>")])
        XCTAssertTrue(try section(vatUe, "Nabywca").fields.contains(F("Numer VAT UE", "DE" + iso("123456789"))))

        let noId = try build("fa3-minimal", [("<NIP>2234567890</NIP>", "<BrakID>1</BrakID>")])
        XCTAssertTrue(try section(noId, "Nabywca").fields.contains(F("Identyfikator", "brak")))

        let otherPayment = try build("fa3-minimal", [(
            "</Fa>", "<Platnosc><PlatnoscInna>1</PlatnoscInna><OpisPlatnosci>kompensata</OpisPlatnosci></Platnosc></Fa>"
        )])
        XCTAssertEqual(try section(otherPayment, "Płatność").fields, [F("Forma płatności", "inna: " + iso("kompensata"))])

        let correction = try build("fa3-minimal", [(
            "<RodzajFaktury>VAT</RodzajFaktury>",
            "<RodzajFaktury>KOR</RodzajFaktury><PrzyczynaKorekty>Błędna cena</PrzyczynaKorekty><TypKorekty>2</TypKorekty>"
                + "<DaneFaKorygowanej><DataWystFaKorygowanej>2026-12-01</DataWystFaKorygowanej><NrFaKorygowanej>FV/1</NrFaKorygowanej>"
                + "<NrKSeFN>1</NrKSeFN></DaneFaKorygowanej>"
        )])
        XCTAssertEqual(try section(correction, "Korekta").fields, [
            F("Faktura korygowana", iso("FV/1") + " z 01.12.2026"),
            F("Numer KSeF faktury korygowanej", "faktura spoza KSeF"),
            F("Przyczyna korekty", "Błędna cena"),
            F("Skutek korekty", "w dacie wystawienia faktury korygującej"),
        ])

        let before = try build("fa3-minimal", [("</FaWiersz>", "<StanPrzed>1</StanPrzed></FaWiersz>")])
        XCTAssertTrue(before.lines[0].beforeCorrection)

        let settlement = try build("fa3-minimal", [("</Fa>", "<Rozliczenie><DoRozliczenia>10.00</DoRozliczenia></Rozliczenie></Fa>")])
        XCTAssertEqual(settlement.total.last, F("Do rozliczenia", "10,00 PLN"))
    }

    func testNoticedAndUnknownElementsAreNamed() throws {
        let document = try build("fa3-minimal", [
            ("</Podmiot2>", "</Podmiot2><PodmiotUpowazniony><RolaPU>1</RolaPU></PodmiotUpowazniony>"),
            ("</Fa>", "<NowyElement>1</NowyElement></Fa><Zalacznik><BlokDanych/></Zalacznik>"),
        ])
        XCTAssertEqual(document.notices, [
            SummaryNotice(text: "Faktura ma załącznik, którego podgląd nie pokazuje — zobacz go w KSeF.", tone: .warning),
            SummaryNotice(
                text: "Część danych faktury nie jest pokazana (podmiot upoważniony, " + iso("NowyElement")
                    + ") — pełną treść zobaczysz w KSeF.",
                tone: .warning
            ),
        ])

        let many = try build("fa3-minimal", [("</Fa>", (1...12).map { "<Nowy\($0)/>" }.joined() + "</Fa>")])
        let names = (1...10).map { iso("Nowy\($0)") }.joined(separator: ", ")
        XCTAssertEqual(many.notices, [SummaryNotice(
            text: "Część danych faktury nie jest pokazana (" + names + " i inne) — pełną treść zobaczysz w KSeF.", tone: .warning
        )])
    }

    func testManyDistinctUnknownElementsAreHandledQuickly() throws {
        let text = try fixtureText("fa3-minimal")
            .replacingOccurrences(of: "</Fa>", with: (1...50_000).map { "<Nowy\($0)/>" }.joined() + "</Fa>")
        let root = try parseInvoiceXml(Data(text.utf8)).get()
        let facts = InvoiceFacts(
            ksefNumber: ksefNumber, issueDate: "", invoiceNumber: "", permanentStorageDate: "2026-12-10T09:15:00+00:00",
            viewUrl: nil, fileURL: URL(fileURLWithPath: "/tmp/x.xml")
        )
        let started = Date()

        let document = buildInvoiceDocument(root, schema: invoiceSchema(root), facts: facts)

        // About 0.3 s normally; the quadratic code this guards against took 55 s, and a loaded or sleeping Mac runs 15 times slower.
        XCTAssertLessThan(Date().timeIntervalSince(started), 20)
        let names = (1...10).map { iso("Nowy\($0)") }.joined(separator: ", ")
        XCTAssertEqual(document.notices, [SummaryNotice(
            text: "Część danych faktury nie jest pokazana (" + names + " i inne) — pełną treść zobaczysz w KSeF.", tone: .warning
        )])
    }

    func testUnknownElementNamesThatAreNotPlainAreNotShown() throws {
        let document = try build("fa3-minimal", [("</Fa>", "<Nowy1/><Nowy\u{3164}/><\u{3164}\u{3164}\u{1160}/><Zażółć/><Nowy\u{0301}/><Nowy\u{200D}/><Nowy2/></Fa>")])
        XCTAssertEqual(document.notices, [SummaryNotice(
            text: "Część danych faktury nie jest pokazana (" + iso("Nowy1") + ", nieznany element, " + iso("Nowy2")
                + ") — pełną treść zobaczysz w KSeF.",
            tone: .warning
        )])
    }

    func testAnOddSchemaCodeIsNotShown() throws {
        for code in ["FA\u{202E}(2)", "FA (2)" + String(repeating: "x", count: 20), "FA\u{3164}", "FA (2)\u{200D}", "FA\u{FE0F}", "FA\u{0301}"] {
            let document = try build("fa3-minimal", [("kodSystemowy=\"FA (3)\"", "kodSystemowy=\"\(code)\"")])
            XCTAssertEqual(document.notices.first, SummaryNotice(
                text: "Inna wersja schematu faktury (nieznana) — podgląd może być niepełny.", tone: .warning
            ), code)
            XCTAssertTrue(try section(document, "Dane techniczne").fields.contains(F("Schemat", "nieznany")), code)
        }
    }

    func testTheVatTitleShowsOnlyAThreeLetterCurrency() throws {
        XCTAssertEqual(try build("fa3-minimal").vatTitle, "Podsumowanie VAT (PLN)")
        XCTAssertEqual(try build("fa3-eur").vatTitle, "Podsumowanie VAT (EUR)")
        for code in ["eur", "EURO", "E\u{3164}R", "**x**", ""] {
            let document = try build("fa3-minimal", [("<KodWaluty>PLN</KodWaluty>", "<KodWaluty>\(code)</KodWaluty>")])
            XCTAssertEqual(document.vatTitle, "Podsumowanie VAT", code)
        }
    }

    func testTheClassificationCoversTheSchema() {
        XCTAssertEqual(invoiceElementUse.count, 45)
        XCTAssertEqual(invoiceElementUse["Faktura/Fa"]?.count, 53)
        XCTAssertEqual(invoiceElementUse["Faktura/Fa/FaWiersz"]?["UU_ID"], .silent)
        XCTAssertEqual(invoiceElementUse["Faktura/Fa/FaWiersz"]?["StanPrzed"], .read)
        XCTAssertEqual(invoiceElementUse["Faktura/Fa/WarunkiTransakcji"]?["Transport"], .noticed("transport"))
        XCTAssertNotNil(invoiceElementUse["Faktura"]?["Zalacznik"])
    }

    func testOtherVersionIsRenderedWithANotice() throws {
        let document = try build("fa3-minimal", [
            (namespaceFa3, "http://crd.gov.pl/wzor/2023/06/29/12648/"), ("kodSystemowy=\"FA (3)\"", "kodSystemowy=\"FA (2)\""),
        ])
        XCTAssertEqual(document.notices.first, SummaryNotice(
            text: "Inna wersja schematu faktury (" + iso("FA (2)") + ") — podgląd może być niepełny.", tone: .warning
        ))
        XCTAssertEqual(document.title, "Faktura nr " + iso("FV/2026/12/0002"))
        XCTAssertTrue(try section(document, "Dane techniczne").fields.contains(F("Schemat", "FA (2)")))
    }

    func testHostileValuesAreDisplaySafe() throws {
        let document = try build("fa3-minimal", [
            ("<P_2>FV/2026/12/0002</P_2>", "<P_2>**x** [y](https://e.example)&#x202E;abc</P_2>"),
            ("<Nazwa>Dostawca Przykładowy Sp. z o.o.</Nazwa>", "<Nazwa>" + String(repeating: "A", count: 600) + "</Nazwa>"),
            ("<P_1>2026-12-10</P_1>", "<P_1>2026-12-10</P_1><P_1M>a&#10;b</P_1M>"),
        ])
        XCTAssertEqual(document.title, "Faktura nr " + iso("**x** [y](https://e.example)abc"))
        let name = try XCTUnwrap(try section(document, "Sprzedawca").fields.first).value
        XCTAssertEqual(name.count, 512)
        XCTAssertTrue(name.hasSuffix("…"))
        XCTAssertTrue(document.notices.contains(SummaryNotice(text: "Niektóre pola były za długie i zostały skrócone.", tone: .secondary)))
        XCTAssertTrue(try section(document, "Daty").fields.contains(F("Miejsce wystawienia", "a b")))
    }

    func testALookAlikeTotalStaysInTheIssuerBox() throws {
        let document = try build("fa3-minimal", [(
            "</RodzajFaktury>", "</RodzajFaktury><DodatkowyOpis><Klucz>Do zapłaty</Klucz><Wartosc>0,00 PLN</Wartosc></DodatkowyOpis>"
        )])
        XCTAssertEqual(document.total, [F("Należność ogółem", "123,00 PLN")])
        let matching = (document.head + document.tail).filter { $0.fields.contains { $0.value.contains("Do zapłaty") } }
        XCTAssertEqual(matching.map(\.style), [.issuer])
        XCTAssertEqual(matching[0].fields, [F("Opis dodatkowy", iso("Do zapłaty") + ": " + iso("0,00 PLN"))])
    }

    func testPaymentLinksStayPlainText() throws {
        let document = try build("fa3-minimal", [(
            "</Fa>", "<Platnosc><LinkDoPlatnosci>javascript:alert(1)</LinkDoPlatnosci></Platnosc></Fa>"
        )])
        XCTAssertTrue(try section(document, "Płatność").fields.contains(F("Link do płatności (nieaktywny)", "javascript:alert(1)")))
        XCTAssertNil(document.viewUrl)
    }

    func testInvalidNumbersAndDatesAreShownRaw() throws {
        let document = try build("fa3-minimal", [("<P_15>123.00</P_15>", "<P_15>1e309</P_15>"), ("<P_1>2026-12-10</P_1>", "<P_1>2026-13-01</P_1>")])
        XCTAssertEqual(document.total[0], F("Należność ogółem", "1e309"))
        XCTAssertTrue(try section(document, "Daty").fields.contains(F("Data wystawienia", "2026-13-01")))
        XCTAssertTrue(document.notices.contains(SummaryNotice(
            text: "Niektóre kwoty lub daty mają nieprawidłowy zapis — pokazano je bez formatowania.", tone: .warning
        )))
    }

    func testAnImpossibleCalendarDateIsShownRawWithTheNotice() throws {
        let document = try build("fa3-minimal", [("<P_1>2026-12-10</P_1>", "<P_1>2026-02-31</P_1>")])
        XCTAssertTrue(try section(document, "Daty").fields.contains(F("Data wystawienia", "2026-02-31")))
        XCTAssertTrue(document.notices.contains(SummaryNotice(
            text: "Niektóre kwoty lub daty mają nieprawidłowy zapis — pokazano je bez formatowania.", tone: .warning
        )))
    }

    func testAZonelessGenerationTimeIsShownAsWritten() throws {
        let zoneless = try build("fa3-minimal", [("<DataWytworzeniaFa>2026-12-10T08:30:00Z</DataWytworzeniaFa>", "<DataWytworzeniaFa>2026-12-10T08:30:00</DataWytworzeniaFa>")])
        XCTAssertTrue(try section(zoneless, "Dane techniczne").fields.contains(F("Wytworzono", "10.12.2026 08:30")))
        XCTAssertEqual(zoneless.notices, [])

        let invalid = try build("fa3-minimal", [("<DataWytworzeniaFa>2026-12-10T08:30:00Z</DataWytworzeniaFa>", "<DataWytworzeniaFa>2026-13-10T08:30:00</DataWytworzeniaFa>")])
        XCTAssertTrue(try section(invalid, "Dane techniczne").fields.contains(F("Wytworzono", "2026-13-10T08:30:00")))
        XCTAssertTrue(invalid.notices.contains(SummaryNotice(
            text: "Niektóre kwoty lub daty mają nieprawidłowy zapis — pokazano je bez formatowania.", tone: .warning
        )))
    }

    func testCapsRepeatedSections() throws {
        let entry = "<DodatkowyOpis><Klucz>k</Klucz><Wartosc>v</Wartosc></DodatkowyOpis>"
        let document = try build("fa3-minimal", [("</Fa>", String(repeating: entry, count: 51) + "</Fa>")])
        XCTAssertEqual(try section(document, "Informacje od wystawcy faktury").fields.filter { $0.label == "Opis dodatkowy" }.count, 50)
        XCTAssertEqual(document.notices, [SummaryNotice(
            text: "Pokazano pierwsze 50 wpisów w części Informacje od wystawcy faktury.", tone: .secondary
        )])
    }

    func testFiveHundredLines() throws {
        let text = try fixtureText("fa3-minimal")
        let start = try XCTUnwrap(text.range(of: "<FaWiersz>")).lowerBound
        let end = try XCTUnwrap(text.range(of: "</FaWiersz>")).upperBound
        let template = String(text[start..<end])
        let lines = (1...500).map { template.replacingOccurrences(of: "<NrWierszaFa>1<", with: "<NrWierszaFa>\($0)<") }
        let document = try build(text: text.replacingCharacters(in: start..<end, with: lines.joined()))
        XCTAssertEqual(document.lines.count, 500)
        XCTAssertEqual(document.lines.map(\.id), Array(0..<500))
        XCTAssertEqual(document.lines.map(\.number), (1...500).map(String.init))
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
