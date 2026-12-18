import XCTest

final class MenuModelTests: XCTestCase {
    private let now = Fixtures.now

    private func facts(credential: CredentialFact? = nil, notificationsAllowed: Bool? = true) -> HealthFacts {
        HealthFacts(runStartedAt: nil, notificationsAllowed: notificationsAllowed, alertStyleNone: false, loginItem: .enabled, credential: credential)
    }

    private func make(
        _ snapshot: Snapshot, facts: HealthFacts? = nil, now: Date? = nil, showsOutcome: Bool = true
    ) -> MenuModel {
        MenuModel.make(.success(snapshot), facts: facts ?? self.facts(), now: now ?? self.now, showsOutcome: showsOutcome)
    }

    func testRowTitles() {
        let rows = make(Fixtures.snapshot(invoiceCount: 6)).rows
        XCTAssertEqual(
            rows[0],
            MenuModel.Row(
                title: "\u{2068}Acme Sp. z o.o.\u{2069} · NIP 1111111111 — 1230,00 PLN — 26.11",
                url: URL(string: "https://qr.ksef.mf.gov.pl/invoice/1111111111/26-11-2026/hash1"),
                ksefNumber: "K1"
            )
        )
        XCTAssertEqual(rows[5].title, "\u{2068}NIP 1111111111\u{2069} — 99,00 USD — 21.11")
        XCTAssertEqual(
            menuInvoiceTitle(seller: "Acme", sellerNip: nil, amount: "1,00 PLN", date: "26.11"),
            "\u{2068}Acme\u{2069} — 1,00 PLN — 26.11"
        )
    }

    func testListsEveryRowOfALongerSnapshot() {
        let snapshot = Fixtures.snapshot(invoiceCount: 100)
        let rows = make(snapshot).rows
        XCTAssertEqual(rows.count, 100)
        XCTAssertEqual(rows.map(\.ksefNumber), snapshot.invoices.map(\.ksefNumber))
    }

    func testRowsCarryTheSnapshotKsefNumber() {
        let snapshot = Fixtures.snapshot(invoiceCount: 2)
        XCTAssertEqual(make(snapshot).rows.map(\.ksefNumber), snapshot.invoices.map(\.ksefNumber))
        XCTAssertEqual(make(snapshot).rows.map(\.ksefNumber), ["K1", "K2"])
    }

    func testLongSellerIsCutAtFortyCharacters() {
        let title = menuInvoiceTitle(seller: String(repeating: "x", count: 41), sellerNip: "1111111111", amount: "1,00 PLN", date: "26.11")
        XCTAssertEqual(title, "\u{2068}" + String(repeating: "x", count: 39) + "…\u{2069} · NIP 1111111111 — 1,00 PLN — 26.11")
        let model = make(Fixtures.snapshot(invoiceCount: 5))
        XCTAssertTrue(model.rows[4].title.hasPrefix("\u{2068}Bardzo Długa Nazwa Sprzedawcy Spółka z …\u{2069} · NIP 5555555555"))
    }

    func testHostileSellerCannotReorderOrBreakTheTitle() {
        let hostile = "\u{202E}LTR\u{2066}x\u{2069}\nline2\t**b** [y](https://e.example)\u{2028}\u{2029}"
        let title = menuInvoiceTitle(seller: hostile, sellerNip: "1111111111", amount: "1,00 PLN", date: "26.11")

        XCTAssertTrue(title.hasPrefix("\u{2068}LTRx line2 **b** [y](https://e.example)\u{2069} · NIP"))
        XCTAssertFalse(title.contains("\n") || title.contains("\t") || title.contains("\u{2028}") || title.contains("\u{2029}"))
        XCTAssertFalse(title.contains("\u{202E}") || title.contains("\u{2066}"))
        XCTAssertEqual(title.unicodeScalars.filter { $0.value == 0x2068 }.count, 1)
        XCTAssertEqual(title.unicodeScalars.filter { $0.value == 0x2069 }.count, 1)

        let hostileNip = menuInvoiceTitle(seller: "Acme", sellerNip: "1\u{2069}\n2", amount: "1,00 PLN", date: "26.11")
        XCTAssertEqual(hostileNip, "\u{2068}Acme\u{2069} · NIP 1 2 — 1,00 PLN — 26.11")
    }

    func testAnInvisibleSellerFallsBackToTheNIP() {
        XCTAssertEqual(
            menuInvoiceTitle(seller: "\u{200E}", sellerNip: "1111111111", amount: "1,00 PLN", date: "26.11"),
            "\u{2068}NIP 1111111111\u{2069} — 1,00 PLN — 26.11"
        )
        XCTAssertEqual(
            menuInvoiceTitle(seller: "\u{200E}", sellerNip: nil, amount: "1,00 PLN", date: "26.11"),
            "\u{2068}Sprzedawca bez nazwy\u{2069} — 1,00 PLN — 26.11"
        )
    }

    func testAHostileAmountIsDisplaySafe() {
        let title = menuInvoiceTitle(seller: "Acme", sellerNip: nil, amount: "1,00 \u{202E}PLN\n" + String(repeating: "Z", count: 100), date: "26.11")

        XCTAssertEqual(title, "\u{2068}Acme\u{2069} — 1,00 PLN " + String(repeating: "Z", count: 20) + "… — 26.11")
    }

    func testAnInvisibleSellerInASnapshotRowFallsBackToTheNIP() {
        let good = Fixtures.snapshot()
        let first = good.invoices[0]
        let invisible = Snapshot.Invoice(
            ksefNumber: first.ksefNumber, seller: "\u{200E}", sellerNip: "1111111111", amount: first.amount,
            issueDate: first.issueDate, viewUrl: first.viewUrl
        )
        let snapshot = Snapshot(
            updatedAt: good.updatedAt, status: good.status, reason: good.reason, today: good.today,
            savedToday: good.savedToday, invoices: [invisible]
        )

        XCTAssertEqual(make(snapshot).rows[0].title, "\u{2068}NIP 1111111111\u{2069} — 1230,00 PLN — 26.11")
        XCTAssertEqual(WidgetModel.make(.success(snapshot), now: now).rows[0].seller, "NIP 1111111111")
    }

    func testDisallowedLinkHasNoUrl() {
        let good = Fixtures.snapshot()
        let first = good.invoices[0]
        let hostile = Snapshot.Invoice(
            ksefNumber: first.ksefNumber, seller: first.seller, sellerNip: first.sellerNip, amount: first.amount,
            issueDate: first.issueDate, viewUrl: "https://evil.example/x"
        )
        let snapshot = Snapshot(
            updatedAt: good.updatedAt, status: good.status, reason: good.reason, today: good.today,
            savedToday: good.savedToday, invoices: [hostile] + good.invoices.dropFirst()
        )
        XCTAssertNil(make(snapshot).rows[0].url)
        XCTAssertNotNil(make(snapshot).rows[1].url)
    }

    func testIssuesFollowTheHealthModel() {
        let failed = Fixtures.snapshot(status: .failed, reason: "X")
        XCTAssertEqual(make(failed, showsOutcome: true).issues, [])
        XCTAssertEqual(make(failed, showsOutcome: false).issues, [MenuModel.Line(text: "Błąd pobierania: X", warning: true)])

        let hostile = Fixtures.snapshot(status: .failed, reason: "A\u{202E}\nB" + String(repeating: "x", count: 300))
        XCTAssertEqual(make(hostile, showsOutcome: false).issues.first?.text, "Błąd pobierania: A B" + String(repeating: "x", count: 199 - 20) + "…")

        let partial = Fixtures.snapshot(status: .partial)
        XCTAssertEqual(make(partial, showsOutcome: true).issues, [])
        XCTAssertEqual(make(partial, showsOutcome: false).issues.map(\.text), ["Pobrano częściowo — reszta przy następnym uruchomieniu."])

        let stale = make(failed, now: Fixtures.updatedAt.addingTimeInterval(4 * 3600), showsOutcome: true)
        XCTAssertEqual(stale.issues.map(\.text), ["Dane nieaktualne — ostatnia aktualizacja 26.11 14:00"])
        XCTAssertEqual(
            make(failed, facts: facts(notificationsAllowed: false), now: Fixtures.updatedAt.addingTimeInterval(4 * 3600), showsOutcome: false)
                .issues.map(\.text),
            [
                "Dane nieaktualne — ostatnia aktualizacja 26.11 14:00", "Błąd pobierania: X",
                "Powiadomienia są wyłączone — włącz je w Ustawieniach systemowych",
            ]
        )
    }

    func testMissingSnapshotShowsNoRowsAndNoIssueForIt() {
        let model = MenuModel.make(.failure(.missing), facts: facts(), now: now, showsOutcome: false)
        XCTAssertEqual(model, MenuModel(issues: [], summary: nil, rows: [], emptyText: nil))
    }

    func testUnreadableSnapshotIsAnIssue() {
        let model = MenuModel.make(.failure(.unreadable("bad")), facts: facts(), now: now, showsOutcome: false)
        XCTAssertEqual(model.issues, [MenuModel.Line(text: "Nie można odczytać danych widżetu: bad", warning: true)])
        XCTAssertTrue(model.rows.isEmpty)
    }

    func testSummaryAndEmptyText() {
        let summary = Snapshot.YearSummary(text: "2026 netto · wydatki 1,00 PLN", warning: true)
        XCTAssertEqual(make(Fixtures.snapshot(yearSummary: summary)).summary, MenuModel.Line(text: summary.text, warning: true))
        XCTAssertNil(make(Fixtures.snapshot()).summary)

        XCTAssertEqual(make(Fixtures.snapshot(invoiceCount: 0)).emptyText, "Brak zapisanych faktur.")
        XCTAssertNil(make(Fixtures.snapshot(invoiceCount: 0)).rows.first)
        XCTAssertNil(make(Fixtures.snapshot(status: .failed, reason: "X", invoiceCount: 0)).emptyText)
        XCTAssertNil(make(Fixtures.snapshot()).emptyText)
    }

    func testCredentialLineComesFromFactsNotTheSnapshot() {
        let snapshot = Fixtures.snapshot(credentialNotice: "Certyfikat KSeF wygasa 26.12.2026 19:29 — wybierz nowy w Ustawieniach.")
        let credential = CredentialFact(menuLine: "Certyfikat KSeF wygasa za 5 dni (26.12.2026 19:29)", expired: false)

        let model = make(snapshot, facts: facts(credential: credential))

        XCTAssertEqual(model.issues, [MenuModel.Line(text: credential.menuLine, warning: true, opensSettings: true)])
    }

    func testAllEightRows() {
        XCTAssertEqual(make(Fixtures.snapshot(invoiceCount: 8)).rows.count, 8)
    }
}
