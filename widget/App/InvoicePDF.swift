import KsefCore
import SwiftUI

private extension InvoiceBlock {
    /// A caption or table header is repeated at the top of every page that continues the rows it heads.
    func heads(_ row: InvoiceBlock) -> Bool {
        switch (self, row) {
        case (.linesHeader, .line), (.linesHeader, .orderLine), (.sectionCaption, .sectionField), (.issuerCaption, .issuerField): true
        default: false
        }
    }
}

/// The invoice as an A4 PDF, drawn in memory from the viewer's block views. The views are laid out at the width a 9 pt body
/// needs and scaled down by `scale`, so the screen's column widths work unchanged. No file is written and no `Link` is drawn.
@MainActor
enum InvoicePDF {
    static let pageSize = CGSize(width: 595.28, height: 841.89)
    static let margin: CGFloat = 36
    static let footerHeight: CGFloat = 22
    static let pageHeight: Double = 841.89 - 2 * 36 - 22
    /// The system body font is 13 pt.
    static let scale: CGFloat = 9.0 / 13.0
    static let layoutWidth: CGFloat = (595.28 - 2 * 36) / scale

    enum Failure: Error, Equatable, LocalizedError {
        case doesNotFit

        var errorDescription: String? { "Nie można przygotować PDF: część faktury nie mieści się na stronie." }
    }

    /// The maker's own text is the whole message; any other error comes from writing the file.
    static func alertText(for error: any Error) -> (title: String, detail: String?) {
        if let failure = error as? Failure { return (failure.localizedDescription, nil) }
        return ("Nie można zapisać PDF", error.localizedDescription)
    }

    static func printJobTitle(ksefNumber: String) -> String { "Faktura \(ksefNumber)" }

    struct Layout {
        let document: InvoiceDocument
        let blocks: [InvoiceBlock]
        let gaps: [CGFloat]
        let headers: [Int: ClosedRange<Int>]
        let breaks: PageBreaks?
        /// The widest block as drawn on the page, in points. Nil `breaks` also means a block that is wider than the page.
        let widestBlock: Double
    }

    /// `ambient` exists for the dark-mode test: the pages are always drawn light inside it.
    static func make(_ document: InvoiceDocument, ambient: ColorScheme = .light, pageHeight: Double = pageHeight) throws -> Data {
        guard let layout = layout(for: document, pageHeight: pageHeight), let breaks = layout.breaks else { throw Failure.doesNotFit }
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw Failure.doesNotFit
        }
        for page in breaks.pages.indices {
            let view = pageView(layout, page: page, pageCount: breaks.pages.count)
                .environment(\.colorScheme, .light)
                .environment(\.colorScheme, ambient)
            context.beginPDFPage(nil)
            ImageRenderer(content: view).render { _, draw in draw(context) }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    static func pageBreaks(for document: InvoiceDocument) -> PageBreaks? { layout(for: document)?.breaks }

    static func layout(for document: InvoiceDocument, pageHeight: Double = pageHeight) -> Layout? {
        let blocks = invoiceBlocks(document, splitSections: true)
        let gaps = blocks.indices.map { gap(after: $0, in: blocks) }
        var headers: [Int: ClosedRange<Int>] = [:]
        for (index, block) in blocks.enumerated() {
            var last = index
            while last + 1 < blocks.count, block.heads(blocks[last + 1]) { last += 1 }
            if last > index { headers[index] = (index + 1)...last }
        }
        let sizes = blocks.indices.map { measure(InvoiceBlockView(document: document, block: blocks[$0]).padding(.bottom, gaps[$0])) }
        let heights = sizes.map { Double($0.height) * Double(scale) }
        let widest = (sizes.map { Double($0.width) }.max() ?? 0) * Double(scale)
        let fitsWidth = widest <= Double(layoutWidth * scale) + 0.5
        let breaks = fitsWidth ? paginate(heights: heights, pageHeight: pageHeight, headers: headers) : nil
        return Layout(document: document, blocks: blocks, gaps: gaps, headers: headers, breaks: breaks, widestBlock: widest)
    }

    /// The blocks of a page, with the lines header repeated first when the page continues a table: no footer, at layout width.
    static func pageContent(_ layout: Layout, page: Int) -> some View {
        let breaks = layout.breaks
        let range = breaks?.pages[page] ?? 0..<0
        var indices = Array(range)
        if breaks?.repeatsHeader[page] == true, let header = layout.headers.first(where: { $0.value.contains(range.lowerBound) })?.key {
            indices.insert(header, at: 0)
        }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(indices, id: \.self) { blockView(layout.document, layout.blocks[$0], gap: layout.gaps[$0]) }
        }
        .frame(width: layoutWidth, alignment: .topLeading)
    }

    private static func pageView(_ layout: Layout, page: Int, pageCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            pageContent(layout, page: page)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: pageSize.width - 2 * margin, height: pageHeight, alignment: .topLeading)
            InvoicePdfFooter(ksefNumber: layout.document.ksefNumber, page: page + 1, pageCount: pageCount)
                .frame(height: footerHeight, alignment: .bottomLeading)
        }
        .padding(margin)
        .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
    }

    private static func blockView(_ document: InvoiceDocument, _ block: InvoiceBlock, gap: CGFloat) -> some View {
        InvoiceBlockView(document: document, block: block)
            .padding(.bottom, gap)
            .frame(width: layoutWidth, alignment: .topLeading)
    }

    /// The block's own size when it is offered the layout width: a block that cannot shrink to it reports more.
    private static func measure(_ view: some View) -> CGSize {
        var measured = CGSize.zero
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: layoutWidth, height: nil)
        renderer.render { size, _ in measured = size }
        return measured
    }

    /// The spacing the screen has between these blocks; the space between blocks belongs to the block above it.
    private static func gap(after index: Int, in blocks: [InvoiceBlock]) -> CGFloat {
        switch (blocks[index], index + 1 < blocks.count ? blocks[index + 1] : nil) {
        case (.linesHeader, _): 6
        case (.line, .line?), (.orderLine, .orderLine?), (.issuerField, .issuerField?): 4
        case (.issuerCaption, .issuerField?): 8
        case (.sectionCaption, .sectionField?): 6
        case (.sectionField, .sectionField?): 4
        default: 12
        }
    }
}
