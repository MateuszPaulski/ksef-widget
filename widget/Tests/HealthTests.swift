import XCTest

final class HealthTests: XCTestCase {
    private let now = Fixtures.updatedAt.addingTimeInterval(5 * 3600)
    private let notice = "Certyfikat KSeF wygasa 26.12.2026 19:29 — wybierz nowy w Ustawieniach."

    private func facts(
        runStartedAt: Date? = nil, notificationsAllowed: Bool? = true, alertStyleNone: Bool = false,
        loginItem: LoginItemFact = .enabled, credential: CredentialFact? = nil, salesProblem: String? = nil,
        ledgerProblem: String? = nil
    ) -> HealthFacts {
        HealthFacts(
            runStartedAt: runStartedAt, notificationsAllowed: notificationsAllowed, alertStyleNone: alertStyleNone,
            loginItem: loginItem, credential: credential, salesProblem: salesProblem, ledgerProblem: ledgerProblem
        )
    }

    func testOrderAndTextsWithAllFacts() {
        let snapshot = Fixtures.snapshot(status: .failed, reason: "X", credentialNotice: notice)
        let all = facts(
            runStartedAt: now.addingTimeInterval(-20 * 60), notificationsAllowed: false, alertStyleNone: true, loginItem: .off,
            credential: CredentialFact(menuLine: "Certyfikat KSeF wygasa za 5 dni (31.12.2026 19:29)", expired: false)
        )

        let issues = health(.success(snapshot), facts: all, now: now)

        XCTAssertEqual(issues.map(\.kind), [.stale, .runStuck, .failed, .credentialExpiring, .notificationsOff, .alertStyleNone, .loginItem])
        XCTAssertEqual(issues.map(\.text), [
            "Dane nieaktualne — ostatnia aktualizacja 26.11 14:00",
            "Pobieranie trwa od 18:40 — jeśli widać okno Pęku kluczy, potwierdź je.",
            "Błąd pobierania: X",
            "Certyfikat KSeF wygasa za 5 dni (31.12.2026 19:29)",
            "Powiadomienia są wyłączone — włącz je w Ustawieniach systemowych",
            "Powiadomienia KSeF nie pojawiają się na ekranie — w Ustawieniach systemowych › Powiadomienia › KSeF wybierz styl „Banery” lub „Alerty”.",
            "KSeF nie uruchomi się po zalogowaniu — włącz to w Ustawieniach…",
        ])
        XCTAssertEqual(issues.map(\.severity), [.error, .error, .error, .warning, .error, .warning, .warning])
    }

    func testSalesProblemIsAWarning() {
        let all = facts(
            notificationsAllowed: false, credential: CredentialFact(menuLine: "Certyfikat KSeF wygasa za 5 dni (31.12.2026 19:29)", expired: false),
            salesProblem: "Skrót pobranej faktury X nie zgadza się z metadanymi KSeF"
        )

        let issues = health(.success(Fixtures.snapshot()), facts: all, now: Fixtures.now)

        XCTAssertEqual(issues.map(\.kind), [.credentialExpiring, .salesDownload, .notificationsOff])
        XCTAssertEqual(issues[1], HealthIssue(
            kind: .salesDownload, text: "Nie pobrano faktur sprzedaży: Skrót pobranej faktury X nie zgadza się z metadanymi KSeF", severity: .warning
        ))
        XCTAssertFalse(iconWarns([issues[1]]))
    }

    func testSalesProblemTextIsDisplaySafe() {
        let hostile = health(.success(Fixtures.snapshot()), facts: facts(salesProblem: "a\u{202E}b\nc"), now: Fixtures.now)
        XCTAssertEqual(hostile.map(\.text), ["Nie pobrano faktur sprzedaży: ab c"])

        let invisible = health(.success(Fixtures.snapshot()), facts: facts(salesProblem: "\u{200E}"), now: Fixtures.now)
        XCTAssertEqual(invisible.map(\.text), ["Nie pobrano faktur sprzedaży."])

        XCTAssertEqual(health(.success(Fixtures.snapshot()), facts: facts(), now: Fixtures.now), [])
        XCTAssertEqual(health(.success(Fixtures.snapshot()), facts: nil, now: Fixtures.now), [])
    }

    func testLedgerProblemIsAWarningRightAfterTheSalesOne() {
        let all = facts(
            notificationsAllowed: false, credential: CredentialFact(menuLine: "Certyfikat KSeF wygasa za 5 dni (31.12.2026 19:29)", expired: false),
            salesProblem: "S", ledgerProblem: "KSeF odpowiedział 500 na POST /invoices/query/metadata: boom"
        )

        let issues = health(.success(Fixtures.snapshot()), facts: all, now: Fixtures.now)

        XCTAssertEqual(issues.map(\.kind), [.credentialExpiring, .salesDownload, .ledgerUpdate, .notificationsOff])
        XCTAssertEqual(issues[2], HealthIssue(
            kind: .ledgerUpdate, text: "Podsumowanie nie zostało zaktualizowane: KSeF odpowiedział 500 na POST /invoices/query/metadata: boom",
            severity: .warning
        ))
        XCTAssertFalse(iconWarns([issues[2]]))
    }

    func testLedgerProblemTextIsDisplaySafe() {
        let hostile = health(.success(Fixtures.snapshot()), facts: facts(ledgerProblem: "a\u{202E}b\nc"), now: Fixtures.now)
        XCTAssertEqual(hostile.map(\.text), ["Podsumowanie nie zostało zaktualizowane: ab c"])

        let long = health(.success(Fixtures.snapshot()), facts: facts(ledgerProblem: String(repeating: "x", count: 300)), now: Fixtures.now)
        XCTAssertEqual(long.map(\.text), ["Podsumowanie nie zostało zaktualizowane: " + String(repeating: "x", count: 199) + "…"])

        let invisible = health(.success(Fixtures.snapshot()), facts: facts(ledgerProblem: "\u{200E}"), now: Fixtures.now)
        XCTAssertEqual(invisible.map(\.text), ["Podsumowanie nie zostało zaktualizowane."])
    }

    func testWidgetUsesTheSnapshotOnly() {
        let fresh = Fixtures.now
        XCTAssertEqual(
            health(.success(Fixtures.snapshot(credentialNotice: notice)), facts: nil, now: fresh),
            [HealthIssue(kind: .credentialExpiring, text: notice, severity: .warning)]
        )
        let partial = health(.success(Fixtures.snapshot(status: .partial, credentialNotice: notice)), facts: nil, now: fresh)
        XCTAssertEqual(partial.map(\.kind), [.partial, .credentialExpiring])
        XCTAssertEqual(health(.success(Fixtures.snapshot()), facts: nil, now: fresh), [])
        XCTAssertEqual(health(.success(Fixtures.snapshot(credentialNotice: notice)), facts: facts(), now: fresh), [])
        XCTAssertEqual(
            health(.failure(.unreadable("bad")), facts: nil, now: fresh),
            [HealthIssue(kind: .unreadable, text: "Nie można odczytać danych widżetu: bad", severity: .error)]
        )
        XCTAssertEqual(health(.failure(.missing), facts: nil, now: fresh), [])
    }

    func testWidgetShowsAnExpiredCertificateAsAnError() {
        let expiredNotice = "Certyfikat KSeF wygasł 26.12.2026 19:29 — wybierz nowy w Ustawieniach."
        var snapshot = Fixtures.snapshot(credentialNotice: expiredNotice)
        snapshot.credentialExpired = true

        XCTAssertEqual(
            health(.success(snapshot), facts: nil, now: Fixtures.now),
            [HealthIssue(kind: .credentialExpired, text: expiredNotice, severity: .error)]
        )

        var partial = Fixtures.snapshot(status: .partial, credentialNotice: expiredNotice)
        partial.credentialExpired = true
        let issues = health(.success(partial), facts: nil, now: Fixtures.now)
        XCTAssertEqual(issues.map(\.kind), [.credentialExpired, .partial])
        XCTAssertEqual(issues.map(\.severity), [.error, .warning])

        var failed = Fixtures.snapshot(status: .failed, reason: "X", credentialNotice: expiredNotice)
        failed.credentialExpired = true
        XCTAssertEqual(health(.success(failed), facts: nil, now: Fixtures.now).map(\.kind), [.failed, .credentialExpired])

        snapshot.credentialExpired = false
        XCTAssertEqual(health(.success(snapshot), facts: nil, now: Fixtures.now).map(\.kind), [.credentialExpiring])
    }

    func testFactsWinOverTheSnapshotsExpiredMark() {
        var snapshot = Fixtures.snapshot(credentialNotice: notice)
        snapshot.credentialExpired = true
        XCTAssertEqual(health(.success(snapshot), facts: facts(), now: Fixtures.now), [])
    }

    func testTheBannerShowsADisplaySafeFailureReason() {
        let hostile = Fixtures.snapshot(status: .failed, reason: "A\u{202E}\nB\u{2066}" + String(repeating: "x", count: 300))
        let text = health(.success(hostile), facts: nil, now: Fixtures.now).first?.text

        XCTAssertEqual(text, "Błąd pobierania: A B" + String(repeating: "x", count: 199 - 3) + "…")
        XCTAssertFalse(text?.contains("\u{202E}") ?? true)
        XCTAssertFalse(text?.contains("\n") ?? true)
    }

    func testAFailureWithoutAVisibleReasonShowsAPlainBanner() {
        for reason in [nil, "", " \u{200E}\u{3164}\n"] as [String?] {
            let snapshot = Fixtures.snapshot(status: .failed, reason: reason)

            XCTAssertEqual(health(.success(snapshot), facts: nil, now: Fixtures.now).first?.text, "Błąd pobierania", reason ?? "nil")
        }
    }

    func testRunStuck() {
        let snapshot = Fixtures.snapshot()
        let at14 = facts(runStartedAt: Fixtures.now.addingTimeInterval(-14 * 60))
        XCTAssertEqual(health(.success(snapshot), facts: at14, now: Fixtures.now), [])

        let at16 = facts(runStartedAt: Fixtures.now.addingTimeInterval(-16 * 60))
        let issues = health(.success(snapshot), facts: at16, now: Fixtures.now)
        XCTAssertEqual(issues.map(\.kind), [.runStuck])
        XCTAssertEqual(issues.first?.severity, .error)
    }

    func testLoginItemNeedsApproval() {
        let issues = health(.success(Fixtures.snapshot()), facts: facts(loginItem: .needsApproval), now: Fixtures.now)
        XCTAssertEqual(issues, [HealthIssue(
            kind: .loginItem, text: "Zatwierdź KSeF w Ustawieniach systemowych › Ogólne › Rzeczy otwierane podczas logowania.",
            severity: .warning
        )])
    }

    func testIconWarnsOnErrorsOnly() {
        let snapshot = Fixtures.snapshot(status: .partial)
        let warningsOnly = health(.success(snapshot), facts: facts(alertStyleNone: true), now: Fixtures.now)
        XCTAssertEqual(warningsOnly.map(\.kind), [.partial, .alertStyleNone])
        XCTAssertFalse(iconWarns(warningsOnly))

        let withError = health(.success(snapshot), facts: facts(notificationsAllowed: false, alertStyleNone: true), now: Fixtures.now)
        XCTAssertTrue(iconWarns(withError))

        let unknown = health(.success(Fixtures.snapshot()), facts: facts(notificationsAllowed: nil), now: Fixtures.now)
        XCTAssertEqual(unknown, [])
    }

    func testCredentialExpiredIsAnError() {
        let expired = CredentialFact(menuLine: "Certyfikat KSeF wygasł 26.12.2026 19:29", expired: true)
        let snapshot = Fixtures.snapshot(status: .failed, reason: "X")

        let issues = health(.success(snapshot), facts: facts(credential: expired), now: Fixtures.now)

        XCTAssertEqual(issues.map(\.kind), [.failed, .credentialExpired])
        XCTAssertEqual(issues.last?.severity, .error)
        XCTAssertTrue(iconWarns(issues))
    }
}
