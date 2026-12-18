import XCTest

func forbiddenSourceLines(in text: String) -> [String] {
    let pattern = try! NSRegularExpression(pattern: #"import WebKit|WKWebView|XMLDocument|byApplyingXSLT|NSAttributedString\(html|\(markdown:"#)
    return text.components(separatedBy: "\n").filter {
        pattern.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil
    }
}

/// Every way the app could put something on a pasteboard, drag it or share it, other than through `PlainTextPasteboard`.
let pasteboardTokens = [
    "NSPasteboard", "setString(", ".pasteboard", ".onCopyCommand", ".draggable", ".onDrag(", ".copyable(", ".cuttable(", "NSItemProvider", "ShareLink", "NSSharingService",
    "writeObjects(", "setData(", ".rtf", ".html", "NSPasteboard.PasteboardType(",
]

func forbiddenPasteboardTokens(in text: String) -> [String] {
    pasteboardTokens.filter { text.contains($0) }
}

final class SourceCheckTests: XCTestCase {
    private let widgetDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func swiftFiles(in folder: String) -> [URL] {
        let root = widgetDirectory.appendingPathComponent(folder)
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        return (enumerator?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
    }

    func testNoWebKitXsltOrHtmlInSources() throws {
        for folder in ["App", "Core", "Shared"] {
            let files = swiftFiles(in: folder)
            XCTAssertFalse(files.isEmpty, folder)
            for file in files {
                XCTAssertEqual(forbiddenSourceLines(in: try String(contentsOf: file, encoding: .utf8)), [], file.lastPathComponent)
            }
        }
        for name in ["InvoiceXml.swift", "InvoiceDocument.swift", "InvoiceLocate.swift"] {
            let file = widgetDirectory.appendingPathComponent("Core/\(name)")
            guard FileManager.default.fileExists(atPath: file.path) else {
                XCTFail("\(name) is named in this check and must exist")
                continue
            }
            XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("URLSession"), name)
        }
    }

    func testOnlyThePlainTextWriterTouchesThePasteboard() throws {
        let writer = "PlainTextPasteboard.swift"
        let files = swiftFiles(in: "App") + swiftFiles(in: "Shared")
        XCTAssertEqual(files.filter { $0.lastPathComponent == writer }.count, 1)
        for file in files where file.lastPathComponent != writer {
            XCTAssertEqual(forbiddenPasteboardTokens(in: try String(contentsOf: file, encoding: .utf8)), [], file.lastPathComponent)
        }
        let text = try String(contentsOf: try XCTUnwrap(files.first { $0.lastPathComponent == writer }), encoding: .utf8)
        XCTAssertTrue(text.contains("NSPasteboard"))
        XCTAssertEqual(text.components(separatedBy: "setString(").count - 1, 1)
        XCTAssertTrue(text.contains("forType: .string"))
        XCTAssertTrue(text.contains("private let pasteboard"), "the writer keeps its pasteboard private")
        for forbidden in ["setData(", "writeObjects(", ".rtf", ".html", "NSPasteboard.PasteboardType("] {
            XCTAssertFalse(text.contains(forbidden), forbidden)
        }
    }

    func testThePasteboardMatcherCatchesEveryRoute() {
        for token in pasteboardTokens {
            XCTAssertTrue(forbiddenPasteboardTokens(in: "let x = y\(token) // z").contains(token), token)
        }
        for snippet in ["Text(x).copyable([x])", "List {}.cuttable(for: X.self) { [] }", "Text(x).onDrag { provider }"] {
            XCTAssertFalse(forbiddenPasteboardTokens(in: snippet).isEmpty, snippet)
        }
        XCTAssertEqual(forbiddenPasteboardTokens(in: "let plain = PlainTextPasteboard.general\nplain.write(text)"), [])
    }

    func testTheMatcherCatchesAPlantedImport() {
        XCTAssertEqual(forbiddenSourceLines(in: "import WebKit\nlet x = 1"), ["import WebKit"])
        XCTAssertEqual(forbiddenSourceLines(in: "let markdown = 1"), [])
    }
}
