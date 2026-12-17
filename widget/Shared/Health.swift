import Foundation

enum HealthSeverity: Equatable { case error, warning }

// Declaration order is display order.
enum HealthKind: Int, Comparable {
    case unreadable, stale, runStuck, failed, credentialExpired, partial
    case credentialExpiring, salesDownload, ledgerUpdate, notificationsOff, alertStyleNone, loginItem

    static func < (lhs: HealthKind, rhs: HealthKind) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct HealthIssue: Equatable {
    let kind: HealthKind
    let text: String
    let severity: HealthSeverity
}

enum LoginItemFact: Equatable { case enabled, off, needsApproval }

struct CredentialFact: Equatable {
    let menuLine: String
    let expired: Bool
}

struct HealthFacts: Equatable {
    var runStartedAt: Date?
    var notificationsAllowed: Bool?
    var alertStyleNone: Bool
    var loginItem: LoginItemFact
    var credential: CredentialFact?
    var salesProblem: String? = nil
    var ledgerProblem: String? = nil
}

private let runStuckAfter: TimeInterval = 15 * 60

/// `facts` is nil in the widget, which sees only the snapshot: the credential state then comes from its notice.
func health(_ snapshot: Result<Snapshot, SnapshotLoadError>, facts: HealthFacts?, now: Date) -> [HealthIssue] {
    var issues: [HealthIssue] = []
    func add(_ kind: HealthKind, _ text: String, _ severity: HealthSeverity) {
        issues.append(HealthIssue(kind: kind, text: text, severity: severity))
    }

    switch snapshot {
    case .failure(.unreadable(let message)):
        add(.unreadable, "Nie można odczytać danych widżetu: \(message)", .error)
    case .failure(.missing):
        break
    case .success(let snapshot):
        if now >= snapshot.updatedAt.addingTimeInterval(WidgetModel.staleAfter) {
            add(.stale, "Dane nieaktualne — ostatnia aktualizacja \(warsawDayMonth(snapshot.updatedAt)) \(warsawClock(snapshot.updatedAt))", .error)
        }
        if snapshot.status == .failed {
            let reason = displayText(snapshot.reason ?? "", limit: 200)
            add(.failed, reason.isEmpty ? "Błąd pobierania" : "Błąd pobierania: \(reason)", .error)
        }
        if snapshot.status == .partial {
            add(.partial, "Pobrano częściowo — reszta przy następnym uruchomieniu.", .warning)
        }
        if facts == nil, let notice = snapshot.credentialNotice {
            if snapshot.credentialExpired == true {
                add(.credentialExpired, notice, .error)
            } else {
                add(.credentialExpiring, notice, .warning)
            }
        }
    }

    if let facts {
        if let started = facts.runStartedAt, now.timeIntervalSince(started) > runStuckAfter {
            add(.runStuck, "Pobieranie trwa od \(warsawClock(started)) — jeśli widać okno Pęku kluczy, potwierdź je.", .error)
        }
        if let credential = facts.credential {
            add(credential.expired ? .credentialExpired : .credentialExpiring, credential.menuLine, credential.expired ? .error : .warning)
        }
        if let problem = facts.salesProblem {
            add(.salesDownload, salesProblemText(problem), .warning)
        }
        if let problem = facts.ledgerProblem {
            add(.ledgerUpdate, ledgerProblemText(problem), .warning)
        }
        if facts.notificationsAllowed == false {
            add(.notificationsOff, "Powiadomienia są wyłączone — włącz je w Ustawieniach systemowych", .error)
        }
        if facts.alertStyleNone {
            add(
                .alertStyleNone,
                "Powiadomienia KSeF nie pojawiają się na ekranie — w Ustawieniach systemowych › Powiadomienia › KSeF wybierz styl „Banery” lub „Alerty”.",
                .warning
            )
        }
        switch facts.loginItem {
        case .enabled: break
        case .off: add(.loginItem, "KSeF nie uruchomi się po zalogowaniu — włącz to w Ustawieniach…", .warning)
        case .needsApproval: add(.loginItem, "Zatwierdź KSeF w Ustawieniach systemowych › Ogólne › Rzeczy otwierane podczas logowania.", .warning)
        }
    }
    return issues.sorted { $0.kind < $1.kind }
}

func iconWarns(_ issues: [HealthIssue]) -> Bool {
    issues.contains { $0.severity == .error }
}

let warsawCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
    return calendar
}()

func warsawClock(_ date: Date) -> String {
    let parts = warsawCalendar.dateComponents([.hour, .minute], from: date)
    return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
}

func warsawDayMonth(_ date: Date) -> String {
    let parts = warsawCalendar.dateComponents([.day, .month], from: date)
    return String(format: "%02d.%02d", parts.day ?? 0, parts.month ?? 0)
}
