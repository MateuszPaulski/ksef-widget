import KsefCore
import SwiftUI

// Every string from the document model is shown through Text(verbatim:): the issuer controls the text, and the
// model only makes it display-safe. The fixed labels are verbatim too, so the whole file has one rule.

private let labelWidth: CGFloat = 160

private let invoiceNote = InvoiceLabels.note
private let issuerCaption = InvoiceLabels.issuerCaption

struct InvoiceActions {
    let openLink: (URL) -> Void
    let showInFinder: (URL) -> Void
    let openFolder: (URL) -> Void
    var savePdf: (InvoiceDocument) -> Void = { _ in }
    var printPdf: (InvoiceDocument) -> Void = { _ in }
    var step: (Int) -> Void = { _ in }
    var copyKsefNumber: (InvoiceDocument) -> Void = { _ in }
    var copyInvoice: (InvoiceDocument) -> Void = { _ in }
}

/// What the `Numer KSeF` row needs for its button. Only the screen builds it: the PDF never gets one.
struct InvoiceKsefCopy {
    let number: String
    let copied: Bool
    let action: () -> Void
}

private func actionButton(_ title: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) { Text(verbatim: title) }
}

struct InvoiceView: View {
    let state: InvoiceViewState
    let actions: InvoiceActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.stepper.isShown {
                stepper(state.stepper)
                Divider()
            }
            switch state.phase {
            case .loading:
                Text(verbatim: "Wczytywanie faktury…").foregroundStyle(.secondary).padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .document(let document):
                toolbar(document)
                Divider()
                ScrollView { InvoiceBody(document: document, ksefCopy: ksefCopy(document)).textSelection(.enabled) }
            case .failure(let failure):
                ScrollView { InvoiceFailureView(failure: failure, actions: actions) }
            }
        }
        .frame(minWidth: 640, minHeight: 480, alignment: .topLeading)
    }

    private func ksefCopy(_ document: InvoiceDocument) -> InvoiceKsefCopy? {
        copyableKsefNumber(document.ksefNumber).map { number in
            InvoiceKsefCopy(number: number, copied: state.copied == .ksefNumber) { actions.copyKsefNumber(document) }
        }
    }

    private func stepper(_ stepper: InvoiceStepper) -> some View {
        HStack(spacing: 8) {
            Button { actions.step(-1) } label: { Text(verbatim: "‹") }.disabled(!stepper.canGoBack)
            Text(verbatim: stepper.label).monospacedDigit()
            Button { actions.step(1) } label: { Text(verbatim: "›") }.disabled(!stepper.canGoForward)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toolbar(_ document: InvoiceDocument) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    if let url = document.viewUrl { actionButton("Otwórz w KSeF") { actions.openLink(url) } }
                    actionButton("Pokaż w Finderze") { actions.showInFinder(document.fileURL) }
                    actionButton("Zapisz PDF…") { actions.savePdf(document) }.keyboardShortcut("s")
                    actionButton("Drukuj…") { actions.printPdf(document) }.keyboardShortcut("p")
                    actionButton(state.copied == .invoice ? "Skopiowano" : "Kopiuj całą fakturę") { actions.copyInvoice(document) }
                        .keyboardShortcut("c", modifiers: [.command, .shift])
                        .help(Text(verbatim: "Kopiuj treść faktury jako zwykły tekst (⇧⌘C)"))
                }
                .disabled(state.preparingPdf)
                if state.preparingPdf { Text(verbatim: "Przygotowywanie PDF…").foregroundStyle(.secondary) }
            }
            Text(verbatim: invoiceNote).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InvoiceFailureView: View {
    let failure: InvoiceFailure
    let actions: InvoiceActions

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: failure.text)
                .font(.title3)
                .foregroundStyle(noticeColor(failure.tone))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            HStack(spacing: 8) {
                if let url = failure.viewUrl { actionButton("Otwórz w KSeF") { actions.openLink(url) } }
                if let url = failure.fileURL { actionButton("Pokaż w Finderze") { actions.showInFinder(url) } }
                if let url = failure.folderURL { actionButton("Otwórz folder faktur") { actions.openFolder(url) } }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The document part of the window. Only the line rows are lazy, so a very long invoice lays out what scrolls into view.
struct InvoiceBody: View {
    let document: InvoiceDocument
    var ksefCopy: InvoiceKsefCopy?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(screenGroups(invoiceBlocks(document)), id: \.self) { group in
                switch group {
                case .block(let block):
                    InvoiceBlockView(document: document, block: block, ksefCopy: ksefCopy)
                case .lines(let header, let rows):
                    VStack(alignment: .leading, spacing: 6) {
                        InvoiceBlockView(document: document, block: header)
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(rows, id: \.self) { InvoiceBlockView(document: document, block: $0) }
                        }
                    }
                case .issuer:
                    if let section = document.tail.first(where: { $0.style == .issuer }) { InvoiceSectionView(section: section, ksefCopy: nil) }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The screen keeps a table in one stack and the issuer box in one frame; the PDF breaks both between blocks.
private enum ScreenGroup: Hashable {
    case block(InvoiceBlock)
    case lines(header: InvoiceBlock, rows: [InvoiceBlock])
    case issuer
}

private func screenGroups(_ blocks: [InvoiceBlock]) -> [ScreenGroup] {
    var groups: [ScreenGroup] = []
    var index = 0
    while index < blocks.count {
        let block = blocks[index]
        index += 1
        switch block {
        case .linesHeader:
            var rows: [InvoiceBlock] = []
            while index < blocks.count, block.heads(blocks[index]) {
                rows.append(blocks[index])
                index += 1
            }
            groups.append(.lines(header: block, rows: rows))
        case .issuerCaption:
            while index < blocks.count, block.heads(blocks[index]) { index += 1 }
            groups.append(.issuer)
        default:
            groups.append(.block(block))
        }
    }
    return groups
}

/// Pinned text, 7 pt: every PDF page says that it is not the official visualisation.
struct InvoicePdfFooter: View {
    let ksefNumber: String
    let page: Int
    let pageCount: Int

    var body: some View {
        Text(verbatim: "Numer KSeF \(ksefNumber) · Podgląd pliku XML z KSeF, nie oficjalna wizualizacja · Strona \(page) z \(pageCount)")
            .font(.system(size: 7))
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

/// One block of the invoice, drawn the same on the screen and in the PDF.
struct InvoiceBlockView: View {
    let document: InvoiceDocument
    let block: InvoiceBlock
    var ksefCopy: InvoiceKsefCopy?

    var body: some View {
        switch block {
        case .notices:
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(document.notices.enumerated()), id: \.offset) { _, notice in
                    Text(verbatim: notice.text).foregroundStyle(noticeColor(notice.tone)).fixedSize(horizontal: false, vertical: true)
                }
            }
        case .title:
            Text(verbatim: document.title).font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        case .section(let part):
            InvoiceSectionView(section: section(part), ksefCopy: ksefCopy)
        case .linesHeader(let orders):
            InvoiceLinesHeader(title: InvoiceLabels.linesTitle(orders: orders), gross: !orders && document.grossBased)
        case .line(let index):
            InvoiceLineRow(line: document.lines[index])
        case .orderLine(let index):
            InvoiceLineRow(line: document.orderLines[index])
        case .vat:
            InvoiceVatTable(document: document)
        case .total:
            InvoiceTotalView(fields: document.total)
        case .sectionCaption(let part):
            Text(verbatim: section(part).title).font(.headline)
        case .sectionField(let part, let index):
            let section = section(part)
            InvoiceFieldRows(fields: [section.fields[index]], boldLabels: section.style == .ksef)
        case .issuerCaption:
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: issuerTitle).font(.headline)
                Text(verbatim: issuerCaption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .issuerRule()
            }
        case .issuerField(let index):
            InvoiceFieldRows(fields: [issuerFields[index]]).issuerRule()
        }
    }

    private func section(_ part: InvoiceSectionPart) -> InvoiceSection {
        switch part {
        case .head(let index): document.head[index]
        case .tail(let index): document.tail[index]
        }
    }

    private var issuerSection: InvoiceSection? { document.tail.first { $0.style == .issuer } }
    private var issuerTitle: String { issuerSection?.title ?? "" }
    private var issuerFields: [InvoiceField] { issuerSection?.fields ?? [] }
}

private extension View {
    /// An empty `Text` that is selectable grows by one line on screen, so the screen keeps the empty ones out of the selection.
    @ViewBuilder
    nonisolated func unselectable(when empty: Bool) -> some View {
        if empty { textSelection(.disabled) } else { self }
    }
}

/// The PDF cannot frame a box that a page break would cut, so each issuer block carries a dashed rule on its left edge.
private extension View {
    func issuerRule() -> some View {
        padding(.leading, 10).overlay(alignment: .leading) {
            VerticalRule().stroke(.secondary, style: StrokeStyle(lineWidth: 1, dash: [5, 3])).frame(width: 1)
        }
    }
}

private struct VerticalRule: Shape {
    func path(in rect: CGRect) -> Path {
        Path {
            $0.move(to: CGPoint(x: rect.midX, y: rect.minY))
            $0.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
    }
}

private struct InvoiceFieldRows: View {
    let fields: [InvoiceField]
    var boldLabels = false
    var ksefCopy: InvoiceKsefCopy?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: field.label)
                        .fontWeight(boldLabels ? .bold : .regular)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .unselectable(when: field.label.isEmpty)
                        .frame(width: labelWidth, alignment: .leading)
                    let value = Text(verbatim: field.value)
                        .font(field.monospaced ? .body.monospaced() : .body)
                        .fixedSize(horizontal: false, vertical: true)
                    if let ksefCopy, field.value == ksefCopy.number {
                        HStack(spacing: 8) {
                            value
                            Button { ksefCopy.action() } label: { Text(verbatim: ksefCopy.copied ? "Skopiowano" : "Kopiuj") }
                                .controlSize(.small)
                                .help(Text(verbatim: "Kopiuj numer KSeF do schowka"))
                                .textSelection(.disabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        value.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}

private struct InvoiceSectionView: View {
    let section: InvoiceSection
    let ksefCopy: InvoiceKsefCopy?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: section.title).font(.headline)
            switch section.style {
            case .plain: InvoiceFieldRows(fields: section.fields)
            case .ksef: InvoiceFieldRows(fields: section.fields, boldLabels: true, ksefCopy: ksefCopy)
            case .issuer: IssuerBox(fields: section.fields)
            }
        }
    }
}

private struct IssuerBox: View {
    let fields: [InvoiceField]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: issuerCaption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            InvoiceFieldRows(fields: fields)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
        }
    }
}

private let numberWidth: CGFloat = 28
private let quantityWidth: CGFloat = 56
private let unitWidth: CGFloat = 44
private let priceWidth: CGFloat = 96
private let discountWidth: CGFloat = 64
private let rateWidth: CGFloat = 56
private let valueWidth: CGFloat = 96

private struct InvoiceLinesHeader: View {
    let title: String
    let gross: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title).font(.headline)
            let columns = InvoiceLabels.lineColumns(gross: gross)
            lineCells(columns[0], columns[1], columns[2], columns[3], columns[4], columns[5], columns[6], columns[7], header: true)
            Divider()
        }
    }
}

private struct InvoiceLineRow: View {
    let line: InvoiceLine

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            lineCells(line.number, line.name, line.quantity, line.unit, line.unitPrice, line.discount, line.rate, line.value, line: line)
            Divider()
        }
    }
}

private func lineCells(
    _ number: String, _ name: String, _ quantity: String, _ unit: String, _ price: String, _ discount: String, _ rate: String,
    _ value: String, header: Bool = false, line: InvoiceLine? = nil
) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
        lineCell(number, width: numberWidth, alignment: .leading, header: header)
        VStack(alignment: .leading, spacing: 2) {
            lineCell(name, alignment: .leading, header: header)
            if line?.beforeCorrection == true {
                Text(verbatim: InvoiceLabels.beforeCorrection).font(.caption.weight(.semibold)).foregroundStyle(.orange)
            }
            if let details = line?.details {
                Text(verbatim: details).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        lineCell(quantity, width: quantityWidth, alignment: .trailing, header: header)
        lineCell(unit, width: unitWidth, alignment: .leading, header: header)
        lineCell(price, width: priceWidth, alignment: .trailing, header: header)
        lineCell(discount, width: discountWidth, alignment: .trailing, header: header)
        lineCell(rate, width: rateWidth, alignment: .trailing, header: header)
        lineCell(value, width: valueWidth, alignment: .trailing, header: header)
    }
}

private func lineCell(_ text: String, width: CGFloat? = nil, alignment: Alignment, header: Bool) -> some View {
    Text(verbatim: text)
        .font(header ? .subheadline.weight(.semibold) : .callout.monospacedDigit())
        .multilineTextAlignment(alignment == .trailing ? .trailing : .leading)
        .fixedSize(horizontal: false, vertical: true)
        .unselectable(when: text.isEmpty)
        .frame(width: width, alignment: alignment)
}

private struct InvoiceVatTable: View {
    let document: InvoiceDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: document.vatTitle).font(.headline)
            Grid(alignment: .topTrailing, horizontalSpacing: 28, verticalSpacing: 4) {
                GridRow {
                    let columns = InvoiceLabels.vatColumns(plnVat: document.showsPlnVat)
                    header(columns[0]).gridColumnAlignment(.leading)
                    header(columns[1])
                    header(columns[2])
                    if document.showsPlnVat { header(columns[3]) }
                }
                Divider()
                ForEach(Array(document.vatRows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        Text(verbatim: row.label).gridColumnAlignment(.leading)
                        Text(verbatim: row.net).font(amountFont)
                        Text(verbatim: row.vat).font(amountFont)
                        if document.showsPlnVat { Text(verbatim: row.vatPln ?? "").font(amountFont) }
                    }
                }
            }
            .fixedSize()
        }
    }

    private func header(_ title: String) -> some View {
        Text(verbatim: title).font(.subheadline.weight(.semibold))
    }
}

private struct InvoiceTotalView: View {
    let fields: [InvoiceField]

    var body: some View {
        if let first = fields.first {
            VStack(alignment: .leading, spacing: 8) {
                Divider()
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: first.label).font(.headline).foregroundStyle(.secondary).frame(width: labelWidth, alignment: .leading)
                    Text(verbatim: first.value).font(.title3.weight(.bold).monospacedDigit())
                }
                InvoiceFieldRows(fields: Array(fields.dropFirst()))
            }
        }
    }
}
