import Foundation

public enum InvoiceSectionPart: Hashable, Sendable { case head(Int), tail(Int) }

/// One unit of the invoice that is never split: the screen and the PDF both lay the document out as this sequence.
public enum InvoiceBlock: Hashable, Sendable {
    case notices, title, section(InvoiceSectionPart), linesHeader(orders: Bool), line(Int), orderLine(Int),
         vat, total, issuerCaption, issuerField(Int), sectionCaption(InvoiceSectionPart), sectionField(InvoiceSectionPart, Int)
}

extension InvoiceBlock {
    /// A caption or table header heads these rows: the screen groups them, the PDF repeats it on every page they continue.
    public func heads(_ row: InvoiceBlock) -> Bool {
        switch (self, row) {
        case (.linesHeader, .line), (.linesHeader, .orderLine), (.sectionCaption, .sectionField), (.issuerCaption, .issuerField): true
        default: false
        }
    }
}

/// The screen keeps a section in one block; with `splitSections` (the PDF) every section is a caption block and one block per
/// field row, so that a page can break between rows.
public func invoiceBlocks(_ document: InvoiceDocument, splitSections: Bool = false) -> [InvoiceBlock] {
    func sectionBlocks(_ part: InvoiceSectionPart, _ section: InvoiceSection) -> [InvoiceBlock] {
        splitSections ? [.sectionCaption(part)] + section.fields.indices.map { .sectionField(part, $0) } : [.section(part)]
    }
    var blocks: [InvoiceBlock] = []
    if !document.notices.isEmpty { blocks.append(.notices) }
    blocks.append(.title)
    for (index, head) in document.head.enumerated() { blocks += sectionBlocks(.head(index), head) }
    if !document.lines.isEmpty { blocks += [.linesHeader(orders: false)] + document.lines.indices.map { .line($0) } }
    if !document.orderLines.isEmpty { blocks += [.linesHeader(orders: true)] + document.orderLines.indices.map { .orderLine($0) } }
    if !document.vatRows.isEmpty { blocks.append(.vat) }
    if !document.total.isEmpty { blocks.append(.total) }
    for (index, tail) in document.tail.enumerated() {
        if tail.style == .issuer {
            blocks += [.issuerCaption] + tail.fields.indices.map { .issuerField($0) }
        } else {
            blocks += sectionBlocks(.tail(index), tail)
        }
    }
    return blocks
}

public struct PageBreaks: Equatable, Sendable {
    public let pages: [Range<Int>]
    public let repeatsHeader: [Bool]
}

/// Greedy; never splits a block. `headers` maps a header block's index to the indices of the line blocks it heads: a page that
/// starts inside that range repeats the header, and a header never ends a page. Nil when a block, plus the header repeated
/// above it, is taller than a page.
public func paginate(heights: [Double], pageHeight: Double, headers: [Int: ClosedRange<Int>]) -> PageBreaks? {
    var pages: [Range<Int>] = []
    var repeats: [Bool] = []
    var start = 0
    var used = 0.0

    func open(at index: Int) {
        start = index
        let header = headers.first { $0.key < index && $0.value.contains(index) }?.key
        used = header.map { heights[$0] } ?? 0
        repeats.append(header != nil)
    }

    guard !heights.isEmpty else { return PageBreaks(pages: [], repeatsHeader: []) }
    open(at: 0)
    for index in heights.indices {
        let next = headers[index] != nil && index + 1 < heights.count ? heights[index + 1] : 0
        let needed = heights[index] + next
        if used + needed > pageHeight, index > start {
            pages.append(start..<index)
            open(at: index)
        }
        if used + needed > pageHeight { return nil }
        used += heights[index]
    }
    pages.append(start..<heights.count)
    return PageBreaks(pages: pages, repeatsHeader: repeats)
}

private let fileNameBytes = 200
private let fileNameTrim = CharacterSet(charactersIn: ".- ")
/// The limit `displayText` applies per Character; removing format scalars here puts runs that it capped separately on one letter.
private let fileNameMarksPerLetter = 4

/// Decides per scalar, never per Character: a Prepend letter such as U+0D4E joins the next scalar into one Character, so a
/// Character-level test let "/" and ":" ride through behind it.
private func fileNamePart(_ text: String) -> String {
    var part = String.UnicodeScalarView()
    var anchored = false
    var marks = 0
    for scalar in displayText(text, limit: 60).unicodeScalars {
        let properties = scalar.properties
        var mapped: Unicode.Scalar
        switch properties.generalCategory {
        case .format:
            continue
        case .nonspacingMark, .spacingMark, .enclosingMark:
            if anchored, marks < fileNameMarksPerLetter { part.append(scalar); marks += 1 }
            continue
        case .control, .lineSeparator, .paragraphSeparator:
            mapped = " "
        default:
            let kept = properties.isAlphabetic || properties.numericType == .decimal || " -_.,()".unicodeScalars.contains(scalar)
            mapped = kept ? scalar : "-"
        }
        if mapped == "-" || mapped == " ", part.last == mapped { continue }
        part.append(mapped)
        anchored = properties.isAlphabetic || properties.numericType == .decimal
        marks = 0
    }
    return String(part).trimmingCharacters(in: fileNameTrim)
}

/// `Faktura <date> <number>.pdf`: at most 83 characters and 200 UTF-8 bytes (the file system refuses more), inside the 100
/// characters the spec allows. A number the filter or the byte bound leaves empty is replaced by the KSeF number.
public func pdfFileName(issueDate: String, invoiceNumber: String, ksefNumber: String) -> String {
    let prefix = "Faktura " + (issueDate.wholeMatch(of: issueDatePattern) != nil ? issueDate + " " : "")
    let suffix = ".pdf"
    func bounded(_ text: String) -> String {
        var room = fileNameBytes - prefix.utf8.count - suffix.utf8.count
        var result = ""
        for character in text {
            room -= String(character).utf8.count
            if room < 0 { break }
            result.append(character)
        }
        return result.trimmingCharacters(in: fileNameTrim)
    }
    var stem = bounded(fileNamePart(invoiceNumber))
    if stem.isEmpty { stem = bounded(fileNamePart(ksefNumber)) }
    return prefix + stem + suffix
}
