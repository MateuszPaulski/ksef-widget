import XCTest
@testable import KsefCore

final class InvoiceBlocksTests: XCTestCase {
    private func document(_ name: String, _ edits: [(String, String)] = []) throws -> InvoiceDocument {
        var text = String(decoding: try invoiceFixture(name), as: UTF8.self)
        for (old, new) in edits {
            XCTAssertTrue(text.contains(old), old)
            text = text.replacingOccurrences(of: old, with: new)
        }
        let facts = InvoiceFacts(
            ksefNumber: "1234567890-20261210-ABCDEF012345-01", issueDate: "2026-12-10", invoiceNumber: "FV/2026/12/0001",
            permanentStorageDate: "2026-12-10T09:15:00.1234567+00:00", viewUrl: nil, fileURL: URL(fileURLWithPath: "/tmp/x.xml")
        )
        return try invoiceDocument(xml: Data(text.utf8), facts: facts).get()
    }

    func testBlocksFollowTheDocumentOrder() throws {
        XCTAssertEqual(invoiceBlocks(try document("fa3-full")), [
            .title, .section(.head(0)), .section(.head(1)), .section(.head(2)), .section(.head(3)), .section(.head(4)), .section(.head(5)),
            .linesHeader(orders: false), .line(0), .line(1), .line(2), .line(3), .line(4), .line(5), .vat, .total,
            .section(.tail(0)), .section(.tail(1)), .section(.tail(2)), .issuerCaption,
            .issuerField(0), .issuerField(1), .issuerField(2), .issuerField(3), .issuerField(4), .issuerField(5),
            .section(.tail(4)), .section(.tail(5)),
        ])
    }

    func testBlocksOfTheAdvanceFixture() throws {
        XCTAssertEqual(invoiceBlocks(try document("fa3-zal")), [
            .title, .section(.head(0)), .section(.head(1)), .section(.head(2)), .section(.head(3)),
            .linesHeader(orders: true), .orderLine(0), .orderLine(1), .vat, .total, .section(.tail(0)), .section(.tail(1)),
        ])
        let noticed = try document("fa3-minimal", [("</Fa>", "<NowyElement>1</NowyElement></Fa>")])
        XCTAssertFalse(noticed.notices.isEmpty)
        XCTAssertEqual(invoiceBlocks(noticed).prefix(2), [.notices, .title])
    }

    func testTheSplitBlocksHaveACaptionAndOneBlockPerFieldRow() throws {
        let full = try document("fa3-full")
        let blocks = invoiceBlocks(full, splitSections: true)
        XCTAssertFalse(blocks.contains { if case .section = $0 { true } else { false } })
        for (index, section) in full.head.enumerated() {
            let first = try XCTUnwrap(blocks.firstIndex(of: .sectionCaption(.head(index))))
            XCTAssertEqual(Array(blocks[(first + 1)...].prefix(section.fields.count)), section.fields.indices.map { .sectionField(.head(index), $0) })
        }
        XCTAssertEqual(blocks.filter { $0 == .issuerCaption }.count, 1)
        XCTAssertEqual(invoiceBlocks(full), invoiceBlocks(full, splitSections: false))
    }

    func testHeads() {
        XCTAssertTrue(InvoiceBlock.linesHeader(orders: false).heads(.line(0)))
        XCTAssertTrue(InvoiceBlock.linesHeader(orders: true).heads(.orderLine(0)))
        XCTAssertTrue(InvoiceBlock.sectionCaption(.head(0)).heads(.sectionField(.head(0), 1)))
        XCTAssertTrue(InvoiceBlock.issuerCaption.heads(.issuerField(0)))
        XCTAssertFalse(InvoiceBlock.linesHeader(orders: false).heads(.issuerField(0)))
        XCTAssertFalse(InvoiceBlock.title.heads(.line(0)))
    }

    func testPaginate() {
        func pages(_ heights: [Double], _ headers: [Int: ClosedRange<Int>] = [:]) -> PageBreaks? {
            paginate(heights: heights, pageHeight: 700, headers: headers)
        }
        XCTAssertEqual(pages([100, 50, 300, 300, 300], [1: 2...4]), PageBreaks(pages: [0..<3, 3..<5], repeatsHeader: [false, true]))
        XCTAssertEqual(pages([350, 350]), PageBreaks(pages: [0..<2], repeatsHeader: [false]))
        XCTAssertEqual(pages([]), PageBreaks(pages: [], repeatsHeader: []))
        XCTAssertNil(pages([800]))
        XCTAssertEqual(pages([600, 50, 100], [1: 2...2]), PageBreaks(pages: [0..<1, 1..<3], repeatsHeader: [false, false]))
        XCTAssertNil(pages([50, 680, 680], [0: 1...2]))
        XCTAssertEqual(
            pages([10, 50, 345, 345, 650], [1: 2...4]),
            PageBreaks(pages: [0..<3, 3..<4, 4..<5], repeatsHeader: [false, true, true])
        )
    }

    func testTenThousandLinesPaginate() throws {
        let heights: [Double] = [30, 20] + Array(repeating: 14, count: 10_000)
        let breaks = try XCTUnwrap(paginate(heights: heights, pageHeight: 747.89, headers: [1: 2...10_001]))
        XCTAssertEqual(breaks.pages.count, 197)
        XCTAssertEqual(breaks.pages[0], 0..<51)
        XCTAssertEqual(breaks.pages.dropFirst().dropLast().map(\.count), Array(repeating: 51, count: 195))
        XCTAssertEqual(breaks.pages.last?.count, 6)
        XCTAssertEqual(breaks.repeatsHeader, [false] + Array(repeating: true, count: 196))
    }

    func testPdfFileName() {
        let n = "1234567890-20261210-ABCDEF012345-01"
        func name(_ number: String, date: String = "2026-12-10") -> String {
            pdfFileName(issueDate: date, invoiceNumber: number, ksefNumber: n)
        }
        XCTAssertEqual(name("FV/2026/12/0001"), "Faktura 2026-12-10 FV-2026-12-0001.pdf")
        XCTAssertEqual(name("A:B\\C.."), "Faktura 2026-12-10 A-B-C.pdf")
        XCTAssertEqual(name("FV\u{202E}1"), "Faktura 2026-12-10 FV1.pdf")
        XCTAssertEqual(name(""), "Faktura 2026-12-10 \(n).pdf")
        XCTAssertEqual(name("///"), "Faktura 2026-12-10 \(n).pdf")
        XCTAssertEqual(name(String(repeating: "a", count: 200)), "Faktura 2026-12-10 " + String(repeating: "a", count: 59) + ".pdf")
        XCTAssertEqual(name("Faktura nr 1 / 2026"), "Faktura 2026-12-10 Faktura nr 1 - 2026.pdf")
        XCTAssertEqual(name("ąę/1"), "Faktura 2026-12-10 ąę-1.pdf")
        XCTAssertEqual(name("FV/1", date: "2026/12/10"), "Faktura FV-1.pdf")
    }

    func testPdfFileNameIsBoundedInBytesAtACharacterBoundary() {
        let n = "1234567890-20261210-ABCDEF012345-01"
        let cluster = "a\u{301}\u{302}\u{303}\u{304}"
        let name = pdfFileName(issueDate: "2026-12-10", invoiceNumber: String(repeating: cluster, count: 60), ksefNumber: n)
        XCTAssertLessThanOrEqual(name.utf8.count, 200)
        XCTAssertTrue(name.hasPrefix("Faktura 2026-12-10 ") && name.hasSuffix(".pdf"))
        let part = name.dropFirst("Faktura 2026-12-10 ".count).dropLast(".pdf".count)
        XCTAssertEqual(part, Substring(String(repeating: cluster, count: 19)))

        let plain = pdfFileName(issueDate: "2026-12-10", invoiceNumber: "FV/2026/12/0001", ksefNumber: n)
        XCTAssertEqual(plain, "Faktura 2026-12-10 FV-2026-12-0001.pdf")
    }

    func testPdfFileNameFilterWorksScalarByScalar() {
        let n = "1234567890-20261210-ABCDEF012345-01"
        func name(_ number: String) -> String {
            pdfFileName(issueDate: "2026-12-10", invoiceNumber: number, ksefNumber: n)
        }
        // U+0D4E is a Prepend letter: it joins the next scalar into one Character, so a Character-level filter let "/" through.
        XCTAssertEqual(name("FV\u{0D4E}/2026"), "Faktura 2026-12-10 FV\u{0D4E}-2026.pdf")
        XCTAssertEqual(name("FV\u{0D4E}:1"), "Faktura 2026-12-10 FV\u{0D4E}-1.pdf")
        XCTAssertEqual(name("\u{0D4E}/../\u{0D4E}/x"), "Faktura 2026-12-10 \u{0D4E}-..-\u{0D4E}-x.pdf")
        XCTAssertEqual(name("FV\u{0D4E}\\1"), "Faktura 2026-12-10 FV\u{0D4E}-1.pdf")
        XCTAssertEqual(name("a\u{200D}b\u{200C}c\u{0600}d"), "Faktura 2026-12-10 abcd.pdf")
        XCTAssertEqual(name("a\u{200D}\u{301}b"), "Faktura 2026-12-10 a\u{301}b.pdf")
        XCTAssertEqual(name("a\u{2028}b\u{0}c"), "Faktura 2026-12-10 a b c.pdf")
        XCTAssertEqual(name("a/\u{301}b"), "Faktura 2026-12-10 a-b.pdf")
        XCTAssertEqual(name("a" + String(repeating: "\u{200D}", count: 300)), "Faktura 2026-12-10 a.pdf")
    }

    func testPdfFileNameKeepsAtMostFourMarksPerLetterWhenFormatScalarsSplitTheRuns() {
        let n = "1234567890-20261210-ABCDEF012345-01"
        func name(_ number: String) -> String {
            pdfFileName(issueDate: "2026-12-10", invoiceNumber: number, ksefNumber: n)
        }
        let marks = String(repeating: "\u{301}", count: 4)
        let four = "Faktura 2026-12-10 a" + marks + ".pdf"
        XCTAssertEqual(name("a" + String(repeating: "\u{200B}" + marks, count: 20)), four)
        XCTAssertEqual(name("a" + String(repeating: "\u{0600}" + marks, count: 2)), four)
        XCTAssertEqual(name("a\u{200B}\u{301}\u{301}\u{200D}\u{301}\u{301}\u{2060}\u{301}b" ), "Faktura 2026-12-10 a" + marks + "b.pdf")
    }

    func testPdfFileNameOfPseudoRandomTextHasNoSeparatorControlOrBidiScalar() {
        let n = "1234567890-20261210-ABCDEF012345-01"
        let alphabet: [Unicode.Scalar] = Array("abcXYZ0123456789/\\:. ".unicodeScalars)
            + [0x0D4E, 0x0600, 0x200B, 0x200D, 0x202E, 0x0301, 0x1100, 0x1F600, 0x2028, 0x0000].compactMap(Unicode.Scalar.init)
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) >> 1)
        }
        let bidi: Set<UInt32> = Set([0x061C, 0x200E, 0x200F] + Array(0x202A...0x202E) + Array(0x2066...0x2069))
        let prefix = "Faktura 2026-12-10 "
        for _ in 0..<2_000 {
            let text = String(String.UnicodeScalarView((0..<(next() % 80)).map { _ in alphabet[next() % alphabet.count] }))
            let name = pdfFileName(issueDate: "2026-12-10", invoiceNumber: text, ksefNumber: n)
            let label = "\(text.unicodeScalars.map { String($0.value, radix: 16) }) -> \(name.unicodeScalars.map { String($0.value, radix: 16) })"
            for scalar in name.unicodeScalars {
                XCTAssertFalse(["/", "\\", ":"].contains(scalar), label)
                XCTAssertNotEqual(scalar.properties.generalCategory, .control, label)
                XCTAssertFalse([0x2028, 0x2029].contains(scalar.value) || bidi.contains(scalar.value), label)
            }
            XCTAssertLessThanOrEqual(name.utf8.count, 200, label)
            var run = 0
            for scalar in name.unicodeScalars {
                switch scalar.properties.generalCategory {
                case .nonspacingMark, .spacingMark, .enclosingMark: run += 1
                default: run = 0
                }
                XCTAssertLessThanOrEqual(run, 4, label)
            }
            XCTAssertTrue(
                name.unicodeScalars.starts(with: prefix.unicodeScalars) && name.unicodeScalars.reversed().starts(with: ".pdf".unicodeScalars.reversed()),
                label
            )
            let stem = name.unicodeScalars.dropFirst(prefix.unicodeScalars.count).dropLast(".pdf".unicodeScalars.count)
            XCTAssertFalse([" ", ".", "-"].contains(stem.first ?? "x") || [" ", ".", "-"].contains(stem.last ?? "x"), label)
        }
    }

    func testPdfFileNameFallbackIsFilteredLikeTheNumber() {
        let name = pdfFileName(issueDate: "2026-12-10", invoiceNumber: "", ksefNumber: "a/b\u{202E}c:d")
        XCTAssertEqual(name, "Faktura 2026-12-10 a-bc-d.pdf")
    }

    func testPdfFileNameFallsBackToTheKsefNumberWhenTheByteBoundLeavesNothing() {
        let n = "1234567890-20261210-ABCDEF012345-01"
        let expected = "Faktura 2026-12-10 \(n).pdf"
        let oversized = [
            ("a hangul jamo run", String(repeating: "\u{1100}", count: 100)),
            ("a run of prepend letters", String(repeating: "\u{0D4E}", count: 300) + "a"),
        ]
        for (label, number) in oversized {
            let name = pdfFileName(issueDate: "2026-12-10", invoiceNumber: number, ksefNumber: n)
            XCTAssertEqual(name, expected, label)
            XCTAssertLessThanOrEqual(name.utf8.count, 200, label)
        }
    }

    func testPdfFileNameTrimsWhatTheByteBoundLeavesAtTheEnd() {
        let n = "1234567890-20261210-ABCDEF012345-01"
        let number = String(repeating: "日", count: 58) + ".日"
        let name = pdfFileName(issueDate: "2026-12-10", invoiceNumber: number, ksefNumber: n)
        XCTAssertEqual(name, "Faktura 2026-12-10 " + String(repeating: "日", count: 58) + ".pdf")
        XCTAssertLessThanOrEqual(name.utf8.count, 200)
    }
}
