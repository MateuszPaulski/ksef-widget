import Foundation

/// `text` when it whole-matches `ksefNumberPattern`, else nil: the only KSeF number that may reach the pasteboard.
public func copyableKsefNumber(_ text: String) -> String? {
    text.wholeMatch(of: ksefNumberPattern) != nil ? text : nil
}

/// The viewer's fixed texts, shared by the screen and the plain text.
public enum InvoiceLabels {
    public static let note =
        "Podgląd pliku XML faktury z KSeF przygotowany przez aplikację — to nie jest oficjalna wizualizacja KSeF. Fakturą jest plik XML zapisany w KSeF."
    public static let issuerCaption = "Tekst wpisany przez wystawcę — aplikacja go nie sprawdza."
    public static let beforeCorrection = "przed korektą"

    public static func linesTitle(orders: Bool) -> String { orders ? "Pozycje zamówienia" : "Pozycje" }

    public static func lineColumns(gross: Bool) -> [String] {
        [
            "Lp.", "Nazwa", "Ilość", "J.m.", gross ? "Cena jedn. brutto" : "Cena jedn. netto", "Rabat", "Stawka",
            gross ? "Wartość brutto" : "Wartość netto",
        ]
    }

    public static func vatColumns(plnVat: Bool) -> [String] { ["Stawka", "Netto", "VAT"] + (plnVat ? ["VAT w PLN"] : []) }
}

/// A value can never forge a cell, a row or a line: the only tabs and newlines in the text are the app's own. Invisible
/// (default-ignorable) scalars are dropped so a pasted value cannot differ unseen from the shown one; the balanced isolates stay.
private func flat(_ text: String) -> String {
    var result = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
        switch scalar.value {
        case 0x09, 0x0A, 0x0D, 0x2028, 0x2029: result.append(" ")
        case 0x2068, 0x2069: result.append(scalar)
        default: if !scalar.properties.isDefaultIgnorableCodePoint { result.append(scalar) }
        }
    }
    return String(result)
}

private func fieldLine(_ field: InvoiceField) -> String {
    field.label.isEmpty ? flat(field.value) : "\(flat(field.label)): \(flat(field.value))"
}

private func cells(_ values: [String]) -> String { values.map(flat).joined(separator: "\t") }

/// The invoice as plain text, from the blocks the screen shows: the note, then the blocks separated by an empty line. A
/// block's header and rows are separated by one newline; tables are tab-separated and the issuer's lines start with `| `.
/// U+2068 and U+2069 stay: they keep right-to-left issuer text from reordering the app's own labels where it is pasted.
public func invoicePlainText(_ document: InvoiceDocument) -> String {
    let blocks = invoiceBlocks(document)
    var paragraphs = [flat(InvoiceLabels.note)]
    var index = 0

    func section(_ part: InvoiceSectionPart) -> InvoiceSection {
        switch part {
        case .head(let position): document.head[position]
        case .tail(let position): document.tail[position]
        }
    }

    while index < blocks.count {
        let block = blocks[index]
        index += 1
        switch block {
        case .notices:
            paragraphs.append(document.notices.map { flat($0.text) }.joined(separator: "\n"))
        case .title:
            paragraphs.append(flat(document.title))
        case .section(let part):
            let shown = section(part)
            paragraphs.append(([flat(shown.title)] + shown.fields.map(fieldLine)).joined(separator: "\n"))
        case .linesHeader(let orders):
            var rows: [InvoiceLine] = []
            while index < blocks.count, block.heads(blocks[index]) {
                switch blocks[index] {
                case .line(let position): rows.append(document.lines[position])
                case .orderLine(let position): rows.append(document.orderLines[position])
                default: break
                }
                index += 1
            }
            let lines = [flat(InvoiceLabels.linesTitle(orders: orders)), cells(InvoiceLabels.lineColumns(gross: !orders && document.grossBased))]
                + rows.map(lineRow)
            paragraphs.append(lines.joined(separator: "\n"))
        case .vat:
            let plnVat = document.showsPlnVat
            let rows = document.vatRows.map { row in cells([row.label, row.net, row.vat] + (plnVat ? [row.vatPln ?? ""] : [])) }
            paragraphs.append(([flat(document.vatTitle), cells(InvoiceLabels.vatColumns(plnVat: plnVat))] + rows).joined(separator: "\n"))
        case .total:
            paragraphs.append(document.total.map(fieldLine).joined(separator: "\n"))
        case .issuerCaption:
            var fields: [InvoiceField] = []
            let issuer = document.tail.first { $0.style == .issuer }
            while index < blocks.count, block.heads(blocks[index]) {
                if case .issuerField(let position) = blocks[index], let issuer { fields.append(issuer.fields[position]) }
                index += 1
            }
            let lines = [flat(issuer?.title ?? "")] + ([flat(InvoiceLabels.issuerCaption)] + fields.map(fieldLine)).map { "| " + $0 }
            paragraphs.append(lines.joined(separator: "\n"))
        case .line, .orderLine, .issuerField, .sectionCaption, .sectionField:
            break
        }
    }
    return paragraphs.joined(separator: "\n\n") + "\n"
}

private func lineRow(_ line: InvoiceLine) -> String {
    var name = line.name
    if line.beforeCorrection { name += " (\(InvoiceLabels.beforeCorrection))" }
    if let details = line.details { name += " — \(details)" }
    return cells([line.number, name, line.quantity, line.unit, line.unitPrice, line.discount, line.rate, line.value])
}
