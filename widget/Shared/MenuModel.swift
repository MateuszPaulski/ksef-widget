import Foundation

// What the menu-bar menu lists below its status line. Every string is plain text for an NSMenuItem title.
struct MenuModel: Equatable {
    struct Line: Equatable {
        let text: String
        let warning: Bool
        var opensSettings = false
    }

    struct Row: Equatable {
        let title: String
        let url: URL?
        let ksefNumber: String
    }

    let issues: [Line]
    let summary: Line?
    let rows: [Row]
    let emptyText: String?

    /// `showsOutcome`: the status line already says how the last run ended, so failed and partial are not repeated.
    static func make(
        _ result: Result<Snapshot, SnapshotLoadError>, facts: HealthFacts, now: Date, showsOutcome: Bool
    ) -> MenuModel {
        let widget = WidgetModel.make(result, now: now)
        let invoices = (try? result.get().invoices) ?? []
        let issues = health(result, facts: facts, now: now)
            .filter { !(showsOutcome && ($0.kind == .failed || $0.kind == .partial)) }
            .map { Line(text: menuLineText($0.text), warning: true, opensSettings: $0.kind == .credentialExpiring || $0.kind == .credentialExpired) }
        let rows = zip(invoices, widget.rows).map { invoice, row in
            Row(title: menuInvoiceTitle(seller: row.seller, sellerNip: invoice.sellerNip, amount: row.amount, date: row.date),
                url: row.url, ksefNumber: invoice.ksefNumber
            )
        }
        return MenuModel(
            issues: issues, summary: widget.footer.map { Line(text: menuLineText($0.text), warning: $0.warning) }, rows: rows, emptyText: widget.emptyText
        )
    }
}

// A failure reason can carry text from KSeF: one line, no controls, bounded width.
private func menuLineText(_ text: String) -> String { displayText(text, limit: 200) }

/// The seller sits in a bidi isolate, so nothing in it can reorder the amount, the date or the NIP beside it.
func menuInvoiceTitle(seller: String, sellerNip: String?, amount: String, date: String) -> String {
    let name = sellerDisplayName(seller, nip: sellerNip, limit: 40)
    var nipPart = ""
    if let sellerNip {
        let nip = displayText(sellerNip, limit: 20)
        if !nip.isEmpty, name != "NIP \(nip)" { nipPart = " · NIP \(nip)" }
    }
    return "\u{2068}\(name)\u{2069}\(nipPart) — \(displayText(amount, limit: 30)) — \(date)"
}
