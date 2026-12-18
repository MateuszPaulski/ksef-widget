import Foundation

struct XmlNode: Equatable, Sendable {
    let namespace: String?
    let name: String
    /// Kept only on `KodFormularza`.
    let attributes: [String: String]
    var text = ""
    var textTruncated = false
    var children: [XmlNode] = []

    func child(_ name: String) -> XmlNode? {
        children.first { $0.name == name && $0.namespace == namespace }
    }

    func children(_ name: String) -> [XmlNode] {
        children.filter { $0.name == name && $0.namespace == namespace }
    }
}

enum InvoiceXmlError: Error, Equatable {
    case encoding, doctype, complexity
    case malformed(line: Int, column: Int)

    var text: String {
        switch self {
        case .encoding: "Plik faktury nie jest zapisany w UTF-8 — podgląd wyłączony."
        case .doctype: "Plik faktury zawiera deklarację DOCTYPE — podgląd wyłączony ze względów bezpieczeństwa."
        case .complexity: "Plik faktury ma zbyt złożoną budowę do podglądu."
        case .malformed(let line, let column): "Nie można odczytać pliku XML faktury (wiersz \(line), kolumna \(column))."
        }
    }
}

/// `lines` bounds `FaWiersz` and `ZamowienieWiersz` separately.
let invoiceXmlLimits = (depth: 32, elements: 200_000, lines: 10_000, textScalars: 20_000)

let fa3Namespace = "http://crd.gov.pl/wzor/2025/06/25/13775/"

private let utf8Bom = Data([0xEF, 0xBB, 0xBF])

/// Run before any parser sees the bytes. ASCII-only UTF-16 without a BOM is valid UTF-8 and hides every marker from the
/// scan while `XMLParser` still detects it as UTF-16, so a NUL byte is refused first.
func checkInvoiceBytes(_ data: Data) -> InvoiceXmlError? {
    let body = data.starts(with: utf8Bom) ? data.dropFirst(utf8Bom.count) : data[...]
    if body.contains(0) { return .encoding }
    guard let text = String(data: body, encoding: .utf8) else { return .encoding }
    if let encoding = declaredEncoding(text), encoding.lowercased() != "utf-8" { return .encoding }
    for marker in ["<!DOCTYPE", "<!ENTITY"] where body.range(of: Data(marker.utf8)) != nil { return .doctype }
    return nil
}

private func declaredEncoding(_ text: String) -> String? {
    guard text.hasPrefix("<?xml"), let end = text.range(of: "?>") else { return nil }
    let declaration = text[..<end.lowerBound]
    guard let key = declaration.range(of: "encoding") else { return nil }
    var rest = declaration[key.upperBound...].drop { $0.isWhitespace }
    guard rest.first == "=" else { return nil }
    rest = rest.dropFirst().drop { $0.isWhitespace }
    guard let quote = rest.first, quote == "\"" || quote == "'" else { return nil }
    return String(rest.dropFirst().prefix { $0 != quote })
}

private final class TreeBuilder: NSObject, XMLParserDelegate {
    private(set) var root: XmlNode?
    private(set) var failure: InvoiceXmlError?
    private var stack: [XmlNode] = []
    private var elements = 0
    private var lineCounts: [String: Int] = [:]
    private var textScalars: [Int] = []

    private func abort(_ parser: XMLParser, _ error: InvoiceXmlError) {
        failure = failure ?? error
        parser.abortParsing()
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
        attributes attributeDict: [String: String]
    ) {
        elements += 1
        if elements > invoiceXmlLimits.elements || stack.count >= invoiceXmlLimits.depth {
            return abort(parser, .complexity)
        }
        if elementName == "FaWiersz" || elementName == "ZamowienieWiersz" {
            lineCounts[elementName, default: 0] += 1
            if lineCounts[elementName]! > invoiceXmlLimits.lines { return abort(parser, .complexity) }
        }
        stack.append(XmlNode(
            namespace: namespaceURI?.isEmpty == false ? namespaceURI : nil, name: elementName,
            attributes: elementName == "KodFormularza" ? attributeDict : [:]
        ))
        textScalars.append(0)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        guard let node = stack.popLast() else { return }
        textScalars.removeLast()
        if stack.isEmpty { root = node } else { stack[stack.count - 1].children.append(node) }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard !stack.isEmpty else { return }
        let top = stack.count - 1
        let room = invoiceXmlLimits.textScalars - textScalars[top]
        let kept = string.unicodeScalars.prefix(room)
        stack[top].text.unicodeScalars.append(contentsOf: kept)
        textScalars[top] += kept.count
        if kept.count < string.unicodeScalars.count { stack[top].textTruncated = true }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, foundElementDeclarationWithName elementName: String, model: String) { abort(parser, .doctype) }

    func parser(
        _ parser: XMLParser, foundAttributeDeclarationWithName attributeName: String, forElement elementName: String, type: String?,
        defaultValue: String?
    ) { abort(parser, .doctype) }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) { abort(parser, .doctype) }

    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) {
        abort(parser, .doctype)
    }

    func parser(
        _ parser: XMLParser, foundUnparsedEntityDeclarationWithName name: String, publicID: String?, systemID: String?,
        notationName: String?
    ) { abort(parser, .doctype) }

    func parser(_ parser: XMLParser, foundNotationDeclarationWithName name: String, publicID: String?, systemID: String?) {
        abort(parser, .doctype)
    }

    func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? {
        abort(parser, .doctype)
        return nil
    }
}

/// The hardened parser alone, without the byte pre-checks: it must refuse a DTD even when those are skipped.
func parseTree(_ data: Data) -> Result<XmlNode, InvoiceXmlError> {
    let parser = XMLParser(data: data)
    parser.shouldResolveExternalEntities = false
    parser.externalEntityResolvingPolicy = .never
    parser.allowedExternalEntityURLs = []
    parser.shouldProcessNamespaces = true
    parser.shouldReportNamespacePrefixes = false
    let builder = TreeBuilder()
    parser.delegate = builder
    let completed = parser.parse()
    if let failure = builder.failure { return .failure(failure) }
    if completed, let root = builder.root { return .success(root) }
    return .failure(.malformed(line: parser.lineNumber, column: parser.columnNumber))
}

func parseInvoiceXml(_ data: Data) -> Result<XmlNode, InvoiceXmlError> {
    if let error = checkInvoiceBytes(data) { return .failure(error) }
    return parseTree(data.starts(with: utf8Bom) ? Data(data.dropFirst(utf8Bom.count)) : data)
}

enum InvoiceSchema: Equatable {
    case verified
    case otherVersion(String?)
    case unsupported(String)
}

func invoiceSchema(_ root: XmlNode) -> InvoiceSchema {
    guard root.name == "Faktura" else { return .unsupported(root.name) }
    let code = root.child("Naglowek")?.child("KodFormularza")?.attributes["kodSystemowy"]
    if root.namespace == fa3Namespace, code == "FA (3)" { return .verified }
    return .otherVersion(code?.isEmpty == false ? code : nil)
}
