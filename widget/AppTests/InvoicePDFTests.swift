import PDFKit
import SwiftUI
import XCTest

// In memory only: no window, no panel, no file. The PDF is made with ImageRenderer into a Quartz context over a Data consumer.
@MainActor
final class InvoicePDFTests: XCTestCase {
    private func quartzPdf(_ text: String) throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var box = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        ImageRenderer(content: Text(verbatim: text).font(.system(size: 9)).environment(\.colorScheme, .light))
            .render { _, draw in draw(context) }
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    func testImageRendererPdfTextIsExtractable() throws {
        let document = try XCTUnwrap(PDFDocument(data: quartzPdf("Należność ogółem 15\u{00A0}460,15 PLN")))
        let text = try XCTUnwrap(document.page(at: 0)?.string)
        XCTAssertTrue(text.contains("Należność ogółem"), text)
        XCTAssertTrue(text.contains("460,15"), text)
    }

    // A key Quartz adds on another macOS version fails this test; a key missing there does not.
    private let quartzKeys: Set<String> = ["Producer", "CreationDate", "ModDate"]

    func testQuartzDocumentAttributes() throws {
        let document = try XCTUnwrap(PDFDocument(data: quartzPdf("x")))
        let attributes = document.documentAttributes ?? [:]
        let keys = Set(attributes.keys.compactMap { $0 as? String })
        let forbidden: [PDFDocumentAttribute] = [.titleAttribute, .authorAttribute, .subjectAttribute, .keywordsAttribute, .creatorAttribute]
        for key in forbidden { XCTAssertFalse(keys.contains(key.rawValue), key.rawValue) }
        XCTAssertTrue(keys.isSubset(of: quartzKeys), "\(keys.subtracting(quartzKeys).sorted())")
    }
}
