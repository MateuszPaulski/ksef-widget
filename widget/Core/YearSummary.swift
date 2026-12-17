import Foundation

struct YearSummaryLine: Equatable {
    let text: String
    let warning: Bool
}

func warsawYear(_ date: Date) -> Int {
    Int(warsawDay(date).prefix(4))!
}

/// For the Warsaw year of `now`; `ledgerCompleted` = this run brought both subjects up to date.
func yearSummary(dataDir: URL, ledgerCompleted: Bool, now: Date) -> YearSummaryLine {
    let year = warsawYear(now)
    let ledger: Ledger
    do {
        ledger = try Ledger.open(dataDir: dataDir, truncate: false)
    } catch {
        return YearSummaryLine(text: "\(year) · podsumowanie niedostępne: \(errorMessage(error))", warning: true)
    }
    // A completion time from an earlier year says nothing about this year's totals; a run that just completed has a fresh one.
    let yearBegins = KsefTime.millis(yearStart(year)) ?? .min
    guard let completedAt = ledger.completeAt.flatMap(KsefTime.millis), ledgerCompleted || completedAt >= yearBegins else {
        return YearSummaryLine(text: "\(year) · podsumowanie w przygotowaniu", warning: true)
    }

    var totals: [Subject: Totals] = [:]
    for entry in ledger.entries where entry.issueDate.hasPrefix("\(year)-") {
        guard totals[entry.subjectType, default: Totals()].add(entry.netAmount, entry.currency) else {
            return YearSummaryLine(text: "\(year) · podsumowanie niedostępne: Uszkodzony plik ledger.jsonl", warning: true)
        }
    }
    let state = ledgerCompleted ? "" : " (stan na \(warsawStamp(KsefTime.date(millis: completedAt))))"
    var text = "\(year) netto\(state) · wydatki \(formatTotals(totals[.buyer] ?? Totals())) · przychody \(formatTotals(totals[.seller] ?? Totals()))"
    let skipped = ledger.skipped.filter { $0.ksefNumber.split(separator: "-").dropFirst().first?.hasPrefix("\(year)") == true }.count
    if skipped > 0 { text += " · pominięte: \(skipped)" }
    return YearSummaryLine(text: text, warning: !ledgerCompleted || skipped > 0)
}
