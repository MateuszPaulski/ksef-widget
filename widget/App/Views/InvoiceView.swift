import KsefCore
import SwiftUI

// Every string from the document model is shown through Text(verbatim:): the issuer controls the text, and the
// model only makes it display-safe. The fixed labels are verbatim too, so the whole file has one rule.

private let labelWidth: CGFloat = 160

private let invoiceNote =
    "Podgląd pliku XML faktury z KSeF przygotowany przez aplikację — to nie jest oficjalna wizualizacja KSeF. Fakturą jest plik XML zapisany w KSeF."
private let issuerCaption = "Tekst wpisany przez wystawcę — aplikacja go nie sprawdza."

struct InvoiceActions {
    let openLink: (URL) -> Void
    let showInFinder: (URL) -> Void
    let openFolder: (URL) -> Void
}

private func actionButton(_ title: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) { Text(verbatim: title) }
}

struct InvoiceView: View {
    let state: InvoiceViewState
    let actions: InvoiceActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch state.phase {
            case .loading:
                Text(verbatim: "Wczytywanie faktury…").foregroundStyle(.secondary).padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .document(let document):
                toolbar(document)
                Divider()
                ScrollView { InvoiceBody(document: document) }
            case .failure(let failure):
                ScrollView { InvoiceFailureView(failure: failure, actions: actions) }
            }
        }
        .frame(minWidth: 640, minHeight: 480, alignment: .topLeading)
    }

    private func toolbar(_ document: InvoiceDocument) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let url = document.viewUrl { actionButton("Otwórz w KSeF") { actions.openLink(url) } }
                actionButton("Pokaż w Finderze") { actions.showInFinder(document.fileURL) }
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
            HStack(spacing: 8) {
                if let url = failure.viewUrl { actionButton("Otwórz w KSeF") { actions.openLink(url) } }
                if let url = failure.fileURL { actionButton("Pokaż w Finderze") { actions.showInFinder(url) } }
                actionButton("Otwórz folder faktur") { actions.openFolder(failure.folderURL) }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The document part of the window. Only the line rows are lazy, so a very long invoice lays out what scrolls into view.
struct InvoiceBody: View {
    let document: InvoiceDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(document.notices.enumerated()), id: \.offset) { _, notice in
                Text(verbatim: notice.text).foregroundStyle(noticeColor(notice.tone)).fixedSize(horizontal: false, vertical: true)
            }
            Text(verbatim: document.title).font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(document.head.enumerated()), id: \.offset) { _, section in InvoiceSectionView(section: section) }
            if !document.lines.isEmpty {
                InvoiceLinesTable(title: "Pozycje", lines: document.lines, gross: document.grossBased)
            }
            if !document.orderLines.isEmpty {
                InvoiceLinesTable(title: "Pozycje zamówienia", lines: document.orderLines, gross: false)
            }
            if !document.vatRows.isEmpty { InvoiceVatTable(document: document) }
            InvoiceTotalView(fields: document.total)
            ForEach(Array(document.tail.enumerated()), id: \.offset) { _, section in InvoiceSectionView(section: section) }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct InvoiceFieldRows: View {
    let fields: [InvoiceField]
    var boldLabels = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: field.label)
                        .fontWeight(boldLabels ? .bold : .regular)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: labelWidth, alignment: .leading)
                    Text(verbatim: field.value)
                        .font(field.monospaced ? .body.monospaced() : .body)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

private struct InvoiceSectionView: View {
    let section: InvoiceSection

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: section.title).font(.headline)
            switch section.style {
            case .plain: InvoiceFieldRows(fields: section.fields)
            case .ksef: InvoiceFieldRows(fields: section.fields, boldLabels: true)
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

private struct InvoiceLinesTable: View {
    let title: String
    let lines: [InvoiceLine]
    let gross: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title).font(.headline)
            cells(
                "Lp.", "Nazwa", "Ilość", "J.m.", gross ? "Cena jedn. brutto" : "Cena jedn. netto", "Rabat", "Stawka",
                gross ? "Wartość brutto" : "Wartość netto", header: true
            )
            Divider()
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(lines) { line in
                    cells(line.number, line.name, line.quantity, line.unit, line.unitPrice, line.discount, line.rate, line.value, line: line)
                    Divider()
                }
            }
        }
    }

    private func cells(
        _ number: String, _ name: String, _ quantity: String, _ unit: String, _ price: String, _ discount: String, _ rate: String,
        _ value: String, header: Bool = false, line: InvoiceLine? = nil
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            cell(number, width: numberWidth, alignment: .leading, header: header)
            VStack(alignment: .leading, spacing: 2) {
                cell(name, alignment: .leading, header: header)
                if line?.beforeCorrection == true {
                    Text(verbatim: "przed korektą").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                }
                if let details = line?.details {
                    Text(verbatim: details).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            cell(quantity, width: quantityWidth, alignment: .trailing, header: header)
            cell(unit, width: unitWidth, alignment: .leading, header: header)
            cell(price, width: priceWidth, alignment: .trailing, header: header)
            cell(discount, width: discountWidth, alignment: .trailing, header: header)
            cell(rate, width: rateWidth, alignment: .trailing, header: header)
            cell(value, width: valueWidth, alignment: .trailing, header: header)
        }
    }

    private func cell(_ text: String, width: CGFloat? = nil, alignment: Alignment, header: Bool) -> some View {
        Text(verbatim: text)
            .font(header ? .subheadline.weight(.semibold) : .callout.monospacedDigit())
            .multilineTextAlignment(alignment == .trailing ? .trailing : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: alignment)
    }
}

private struct InvoiceVatTable: View {
    let document: InvoiceDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "Podsumowanie VAT (\(document.vatCurrency))").font(.headline)
            Grid(alignment: .topTrailing, horizontalSpacing: 28, verticalSpacing: 4) {
                GridRow {
                    header("Stawka").gridColumnAlignment(.leading)
                    header("Netto")
                    header("VAT")
                    if document.showsPlnVat { header("VAT w PLN") }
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
