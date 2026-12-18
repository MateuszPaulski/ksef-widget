import AppKit
import XCTest

// A uniquely named pasteboard: the general one is never touched.
@MainActor
final class PlainTextPasteboardTests: XCTestCase {
    private var pasteboard: NSPasteboard!

    override func setUp() async throws {
        pasteboard = NSPasteboard(name: NSPasteboard.Name("ksef-tests-\(UUID().uuidString)"))
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
    }

    func testWritesOnePlainTextItem() {
        PlainTextPasteboard(pasteboard: pasteboard).write("a\tb")

        XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
        XCTAssertEqual(pasteboard.string(forType: .string), "a\tb")
        let types = pasteboard.types ?? []
        XCTAssertTrue(types.contains(.string))
        XCTAssertFalse(types.contains(.rtf) || types.contains(.html))
    }

    func testWritesOnlyAValidKsefNumber() {
        let writer = PlainTextPasteboard(pasteboard: pasteboard)
        let number = "1234567890-20261210-ABCDEF012345-01"

        XCTAssertTrue(writer.writeKsefNumber(number))
        XCTAssertEqual(pasteboard.string(forType: .string), number)
        XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
        XCTAssertFalse((pasteboard.types ?? []).contains { $0 == .rtf || $0 == .html })

        XCTAssertFalse(writer.writeKsefNumber("K1"))
        XCTAssertFalse(writer.writeKsefNumber(number + "\n"))
        XCTAssertEqual(pasteboard.string(forType: .string), number)
    }
}
