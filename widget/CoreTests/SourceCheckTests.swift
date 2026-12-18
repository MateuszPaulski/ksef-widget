import XCTest

func forbiddenSourceLines(in text: String) -> [String] {
    let pattern = try! NSRegularExpression(pattern: #"import WebKit|WKWebView|XMLDocument|byApplyingXSLT|NSAttributedString\(html|\(markdown:"#)
    return text.components(separatedBy: "\n").filter {
        pattern.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil
    }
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

    func testTheMatcherCatchesAPlantedImport() {
        XCTAssertEqual(forbiddenSourceLines(in: "import WebKit\nlet x = 1"), ["import WebKit"])
        XCTAssertEqual(forbiddenSourceLines(in: "let markdown = 1"), [])
    }
}
