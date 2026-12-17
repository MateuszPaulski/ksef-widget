import KsefCore
import SwiftUI

// Every string that came from an invoice is shown through Text(verbatim:): a seller can write Markdown or bidi controls.
// The fixed labels are verbatim too, so the whole file has one rule.

let amountFont = Font.body.monospacedDigit()

func noticeColor(_ tone: SummaryTone) -> Color {
    switch tone {
    case .secondary: .secondary
    case .warning: .orange
    case .error: .red
    }
}

/// The window's content for a loaded summary, as a plain view so renders can host it without a scroll view.
struct SummaryBody: View {
    let content: SummaryContent?
    let loadingText: String?
    /// A failed exclusion write, above everything else.
    var exclusionNotice: SummaryNotice?
    /// False while a run is in progress: a toggle then would be stored but not shown until the run ends.
    var togglesEnabled = true
    /// Party ids that start expanded.
    var expanded: Set<String> = []
    let toggleExclusion: (InvoiceRow, Bool) -> Void
    let open: (URL) -> Void
    let openInvoice: (InvoiceRef) -> Void
    @State private var selectedYear: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let exclusionNotice {
                Text(verbatim: exclusionNotice.text).foregroundStyle(noticeColor(exclusionNotice.tone)).fixedSize(horizontal: false, vertical: true)
            }
            if let loadingText {
                Text(verbatim: loadingText).foregroundStyle(.secondary)
            }
            if let content {
                ForEach(Array(content.notices.enumerated()), id: \.offset) { _, notice in
                    Text(verbatim: notice.text).foregroundStyle(noticeColor(notice.tone)).fixedSize(horizontal: false, vertical: true)
                }
                if !content.estimates.isEmpty { EstimatesSection(cards: content.estimates) }
                if let year = shownYear(content) {
                    VStack(alignment: .leading, spacing: 12) {
                        yearHeader(content)
                        MonthTable(year: year)
                        PartyList(
                            title: "Najwięksi dostawcy", side: .purchase, parties: year.suppliers, expanded: expanded, togglesEnabled: togglesEnabled,
                            toggleExclusion: toggleExclusion, open: open, openInvoice: openInvoice
                        )
                        PartyList(
                            title: "Najwięksi klienci", side: .sale, parties: year.clients, expanded: expanded, togglesEnabled: togglesEnabled,
                            toggleExclusion: toggleExclusion, open: open, openInvoice: openInvoice
                        )
                    }
                    .id(year.year)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func shownYear(_ content: SummaryContent) -> YearContent? {
        content.years.first { $0.year == selectedYear } ?? content.years.first
    }

    @ViewBuilder
    private func yearHeader(_ content: SummaryContent) -> some View {
        if content.years.count > 1 {
            Picker(
                selection: Binding(get: { shownYear(content)?.year ?? 0 }, set: { selectedYear = $0 }),
                content: { ForEach(content.years) { Text(verbatim: String($0.year)).tag($0.year) } },
                label: { EmptyView() }
            )
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        } else if let year = content.years.first {
            Text(verbatim: String(year.year)).font(.headline)
        }
    }
}

private struct EstimatesSection: View {
    let cards: [EstimateCard]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: "Szacunek podatków").font(.headline)
            ForEach(cards) { card in
                GroupBox {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(card.lines.enumerated()), id: \.offset) { _, line in
                            Text(verbatim: line).fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(Array(card.notes.enumerated()), id: \.offset) { _, note in
                            Text(verbatim: note).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                } label: {
                    Text(verbatim: card.title).font(.subheadline.weight(.semibold))
                }
            }
            Text(verbatim: summaryDisclaimer).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct AmountCell: View {
    let lines: [String]
    var bold = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line).font(bold ? amountFont.weight(.bold) : amountFont).lineLimit(1).fixedSize()
            }
        }
    }
}

private struct MonthTable: View {
    let year: YearContent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Grid(alignment: .topTrailing, horizontalSpacing: 18, verticalSpacing: 4) {
                GridRow {
                    header("Miesiąc").gridColumnAlignment(.leading)
                    header("Wydatki netto")
                    header("Przychody netto")
                    header("VAT naliczony")
                    header("VAT należny")
                    header("Różnica")
                }
                Divider()
                ForEach(year.months) { row(for: $0, bold: false) }
                Divider()
                row(for: year.total, bold: true)
            }
            Text(verbatim: "Netto w złotych; kwoty w innych walutach pod kwotą w złotych, bez przeliczania. VAT w złotych dla wszystkich faktur. Różnica = VAT należny − VAT naliczony.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let note = year.captionNote {
                Text(verbatim: note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func header(_ title: String) -> some View {
        Text(verbatim: title).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
    }

    private func row(for row: MonthRow, bold: Bool) -> some View {
        GridRow {
            Text(verbatim: row.label).fontWeight(bold ? .bold : .regular).lineLimit(1).gridColumnAlignment(.leading)
            AmountCell(lines: row.expenses, bold: bold)
            AmountCell(lines: row.incomes, bold: bold)
            AmountCell(lines: [row.inputVat], bold: bold)
            AmountCell(lines: [row.outputVat], bold: bold)
            AmountCell(lines: [row.difference], bold: bold)
        }
    }
}

private struct PartyList: View {
    let title: String
    let side: InvoiceSide
    let parties: [PartyRow]
    let expanded: Set<String>
    let togglesEnabled: Bool
    let toggleExclusion: (InvoiceRow, Bool) -> Void
    let open: (URL) -> Void
    let openInvoice: (InvoiceRef) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title).font(.headline)
            if parties.isEmpty {
                Text(verbatim: "Brak faktur.").foregroundStyle(.secondary)
            }
            ForEach(parties) {
                PartyView(
                    party: $0, side: side, startsExpanded: expanded.contains($0.id), togglesEnabled: togglesEnabled,
                    toggleExclusion: toggleExclusion, open: open, openInvoice: openInvoice
                )
            }
        }
    }
}

private struct PartyView: View {
    let party: PartyRow
    let side: InvoiceSide
    let togglesEnabled: Bool
    let toggleExclusion: (InvoiceRow, Bool) -> Void
    let open: (URL) -> Void
    let openInvoice: (InvoiceRef) -> Void
    @State private var isExpanded: Bool

    init(
        party: PartyRow, side: InvoiceSide, startsExpanded: Bool, togglesEnabled: Bool,
        toggleExclusion: @escaping (InvoiceRow, Bool) -> Void, open: @escaping (URL) -> Void,
        openInvoice: @escaping (InvoiceRef) -> Void
    ) {
        self.party = party
        self.side = side
        self.togglesEnabled = togglesEnabled
        self.toggleExclusion = toggleExclusion
        self.open = open
        self.openInvoice = openInvoice
        _isExpanded = State(initialValue: startsExpanded)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(party.invoices) {
                    InvoiceLine(
                        row: $0, side: side, togglesEnabled: togglesEnabled, toggleExclusion: toggleExclusion, open: open,
                        openInvoice: openInvoice
                    )
                }
            }
            .padding(.top, 4)
            .padding(.leading, 18)
        } label: {
            HStack(spacing: 8) {
                Text(verbatim: party.name).lineLimit(1).truncationMode(.tail).help(party.name)
                if let identifier = party.identifier {
                    Text(verbatim: "· \(identifier)").foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
                }
                Spacer(minLength: 8)
                Text(verbatim: party.amount).font(amountFont).lineLimit(1).fixedSize().layoutPriority(2)
                Text(verbatim: party.count).foregroundStyle(.secondary).lineLimit(1).fixedSize().layoutPriority(2)
            }
        }
    }
}

private struct InvoiceLine: View {
    let row: InvoiceRow
    let side: InvoiceSide
    let togglesEnabled: Bool
    let toggleExclusion: (InvoiceRow, Bool) -> Void
    let open: (URL) -> Void
    let openInvoice: (InvoiceRef) -> Void

    var body: some View {
        let url = KsefLink.allowedURL(row.url)
        HStack(spacing: 8) {
            Button { openInvoice(InvoiceRef(side: side, ksefNumber: row.id, knownViewUrl: url)) } label: { text }
                .buttonStyle(.link)
                .contextMenu {
                    if let url { Button { open(url) } label: { Text(verbatim: "Otwórz w KSeF") } }
                }
            Spacer(minLength: 8)
            Text(verbatim: row.amount)
                .font(amountFont)
                .strikethrough(row.excluded)
                .foregroundStyle(row.excluded ? .secondary : .primary)
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(2)
            if row.excludable {
                Toggle(
                    "Pomiń w szacunku",
                    isOn: Binding(get: { row.excluded }, set: { toggleExclusion(row, $0) })
                )
                .toggleStyle(.checkbox)
                .disabled(!togglesEnabled)
                .fixedSize()
            }
        }
    }

    private var text: some View {
        Text(verbatim: row.text)
            .strikethrough(row.excluded)
            .foregroundStyle(row.excluded ? .secondary : .primary)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(row.text)
    }
}

struct SummaryView: View {
    let state: AppState
    let toggleExclusion: (InvoiceRow, Bool) -> Void
    let open: (URL) -> Void
    let openInvoice: (InvoiceRef) -> Void

    var body: some View {
        ScrollView {
            SummaryBody(
                content: state.summary,
                loadingText: summaryStatusText(runInProgress: state.runInProgress, hasContent: state.summary != nil),
                exclusionNotice: state.exclusionNotice,
                togglesEnabled: !state.runInProgress, toggleExclusion: toggleExclusion, open: open,
                openInvoice: openInvoice
            )
        }
        .frame(minWidth: 720, minHeight: 420)
    }
}
