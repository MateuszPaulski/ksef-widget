import Foundation

public enum InvoiceSide: String, Sendable { case purchase, sale }

public struct InvoiceRef: Hashable, Sendable {
    public let side: InvoiceSide
    public let ksefNumber: String
    /// The caller's allow-listed KSeF link, used only when the index has none.
    public let knownViewUrl: URL?

    public init(side: InvoiceSide, ksefNumber: String, knownViewUrl: URL?) {
        self.side = side
        self.ksefNumber = ksefNumber
        self.knownViewUrl = knownViewUrl
    }

    public var allowedKnownViewUrl: URL? { knownViewUrl.flatMap { KsefLink.allowedURL($0.absoluteString) } }
}

/// At most this many numbers travel in a notification and are opened from one.
let notificationInvoiceCap = 50

/// A notification's `userInfo` is not trusted: only strings that whole-match the KSeF number pattern survive, each once, and
/// reading stops at the cap.
public func invoiceRefs(fromUserInfo userInfo: [AnyHashable: Any]) -> [InvoiceRef] {
    let value = userInfo["ksefNumbers"]
    if let strings = value as? [String] { return distinctRefs(strings) }
    guard let items = value as? [Any] else { return [] }
    return distinctRefs(items.lazy.compactMap { $0 as? String })
}

private func distinctRefs(_ numbers: some Sequence<String>) -> [InvoiceRef] {
    var refs: [InvoiceRef] = []
    var seen = Set<String>()
    for number in numbers where !seen.contains(number) {
        guard number.wholeMatch(of: ksefNumberPattern) != nil else { continue }
        seen.insert(number)
        refs.append(InvoiceRef(side: .purchase, ksefNumber: number, knownViewUrl: nil))
        if refs.count == notificationInvoiceCap { break }
    }
    return refs
}

public enum InvoiceFailureKind: String, Sendable {
    case folder, number, notInIndex, salePending, date, missing, notRegular, unreadable, tooLarge, hash
    case encoding, doctype, complexity, malformed, unsupported
}

public struct InvoiceFailure: Equatable, Sendable {
    public let kind: InvoiceFailureKind
    public let text: String
    public let tone: SummaryTone
    public let viewUrl: URL?
    public let fileURL: URL?
    /// Nil when there is no invoice folder to offer, so the window shows no button for it.
    public let folderURL: URL?

    public init(kind: InvoiceFailureKind, text: String, tone: SummaryTone, viewUrl: URL?, fileURL: URL?, folderURL: URL?) {
        self.kind = kind
        self.text = text
        self.tone = tone
        self.viewUrl = viewUrl
        self.fileURL = fileURL
        self.folderURL = folderURL
    }

    /// Without settings there is no invoice folder: the default one may not be the owner's.
    public static func notConfigured(viewUrl: URL?) -> InvoiceFailure {
        InvoiceFailure(kind: .folder, text: menuStatusLine(.notConfigured), tone: .error, viewUrl: viewUrl, fileURL: nil, folderURL: nil)
    }
}

public enum InvoiceOpenResult: Equatable, Sendable {
    case document(InvoiceDocument)
    case failure(InvoiceFailure)
}

public struct InvoiceReadFailure: Error, Equatable {
    public let kind: InvoiceFailureKind
    public let text: String
}

let invoiceFileLimit = 5 * 1024 * 1024

private extension InvoiceXmlError {
    var kind: InvoiceFailureKind {
        switch self {
        case .encoding: .encoding
        case .doctype: .doctype
        case .complexity: .complexity
        case .malformed: .malformed
        }
    }
}

/// An unsupported root is refused here, before `buildInvoiceDocument` sees it.
public func invoiceDocument(xml: Data, facts: InvoiceFacts) -> Result<InvoiceDocument, InvoiceReadFailure> {
    let root: XmlNode
    switch parseInvoiceXml(xml) {
    case .failure(let error): return .failure(InvoiceReadFailure(kind: error.kind, text: error.text))
    case .success(let tree): root = tree
    }
    let schema = invoiceSchema(root)
    if case .unsupported(let name) = schema {
        let text = "Podgląd nie obsługuje tego rodzaju dokumentu (" + isolated(displayText(name, limit: 40)) + ")."
        return .failure(InvoiceReadFailure(kind: .unsupported, text: text))
    }
    return .success(buildInvoiceDocument(root, schema: schema, facts: facts))
}

private enum FileProblem: Error {
    case missing, notRegular, unreadable
    case tooLarge(bytes: Int)
}

/// `O_NOFOLLOW` and `fstat` on the open descriptor leave no gap between the check and the read.
private func readInvoiceFile(at url: URL) -> Result<Data, FileProblem> {
    let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
    guard descriptor >= 0 else {
        switch errno {
        case ENOENT: return .failure(.missing)
        case ELOOP: return .failure(.notRegular)
        default: return .failure(.unreadable)
        }
    }
    defer { close(descriptor) }
    var info = stat()
    guard fstat(descriptor, &info) == 0 else { return .failure(.unreadable) }
    guard info.st_mode & S_IFMT == S_IFREG else { return .failure(.notRegular) }
    guard info.st_size <= invoiceFileLimit else { return .failure(.tooLarge(bytes: Int(info.st_size))) }
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 65_536)
    while data.count <= invoiceFileLimit {
        let count = read(descriptor, &chunk, min(chunk.count, invoiceFileLimit + 1 - data.count))
        if count < 0 && errno == EINTR { continue }
        guard count >= 0 else { return .failure(.unreadable) }
        if count == 0 { break }
        data.append(contentsOf: chunk[..<count])
    }
    return data.count > invoiceFileLimit ? .failure(.tooLarge(bytes: data.count)) : .success(data)
}

private struct LocatedEntry {
    let invoiceNumber, issueDate, permanentStorageDate, invoiceHash: String
    let sellerNip: String
}

private func locate(_ ref: InvoiceRef, dataDir: URL, settings: Settings) throws -> LocatedEntry? {
    switch ref.side {
    case .purchase:
        return try readIndex(dataDir: dataDir, truncate: false).first { $0.ksefNumber == ref.ksefNumber }.map {
            LocatedEntry(
                invoiceNumber: $0.invoiceNumber, issueDate: $0.issueDate, permanentStorageDate: $0.permanentStorageDate,
                invoiceHash: $0.invoiceHash, sellerNip: $0.sellerNip
            )
        }
    case .sale:
        let lines = try readJsonLines(
            dataDir.appendingPathComponent(salesIndexName), name: salesIndexName, key: \SalesIndexEntry.ksefNumber, truncate: false
        )
        return lines?.items.first { $0.ksefNumber == ref.ksefNumber }.map {
            LocatedEntry(
                invoiceNumber: $0.invoiceNumber, issueDate: $0.issueDate, permanentStorageDate: $0.permanentStorageDate,
                invoiceHash: $0.invoiceHash, sellerNip: settings.nip
            )
        }
    }
}

/// Only reads. The path comes from the validated number and date alone; the entry's `file` field is never read.
public func openInvoice(_ ref: InvoiceRef, settings: Settings) -> InvoiceOpenResult {
    let dataDir = URL(fileURLWithPath: settings.dataDir)
    let known = ref.allowedKnownViewUrl
    func fail(_ kind: InvoiceFailureKind, _ text: String, viewUrl: URL? = known, fileURL: URL? = nil) -> InvoiceOpenResult {
        .failure(InvoiceFailure(
            kind: kind, text: text, tone: kind == .salePending ? .warning : .error, viewUrl: viewUrl, fileURL: fileURL, folderURL: dataDir
        ))
    }

    do { _ = try checkDataFolder(dataDir, settings: settings) } catch { return fail(.folder, displayText(errorMessage(error), limit: 300)) }
    guard ref.ksefNumber.wholeMatch(of: ksefNumberPattern) != nil else {
        return fail(.number, "Nieprawidłowy numer KSeF — nie można otworzyć faktury.")
    }

    let entry: LocatedEntry
    do {
        guard let found = try locate(ref, dataDir: dataDir, settings: settings) else {
            return ref.side == .purchase
                ? fail(.notInIndex, "Tej faktury nie ma w pliku index.jsonl.")
                : fail(.salePending, "Ta faktura sprzedaży nie została jeszcze pobrana — aplikacja pobiera je stopniowo, do 30 na godzinę.")
        }
        entry = found
    } catch {
        return fail(.unreadable, errorMessage(error))
    }

    let year = entry.issueDate.prefix(4)
    let month = entry.issueDate.dropFirst(5).prefix(2)
    guard entry.issueDate.wholeMatch(of: issueDatePattern) != nil, (1...12).contains(Int(month) ?? 0) else {
        return fail(.date, "Nieprawidłowa data faktury w indeksie — nie można otworzyć faktury.")
    }
    let viewUrl = KsefLink.allowedURL(
        invoiceViewUrl(settings.environment, sellerNip: entry.sellerNip, issueDate: entry.issueDate, invoiceHash: entry.invoiceHash)
    )
    let fileURL = dataDir.appendingPathComponent(ref.side == .purchase ? "invoices" : "sales")
        .appendingPathComponent(String(year)).appendingPathComponent(String(month)).appendingPathComponent("\(ref.ksefNumber).xml")

    let bytes: Data
    switch readInvoiceFile(at: fileURL) {
    case .success(let data): bytes = data
    case .failure(.missing):
        return fail(.missing, "Nie znaleziono pliku faktury. Mógł zostać przeniesiony lub usunięty.", viewUrl: viewUrl)
    case .failure(.notRegular):
        return fail(.notRegular, "Plik faktury nie jest zwykłym plikiem — podgląd wyłączony.", viewUrl: viewUrl)
    case .failure(.unreadable):
        return fail(.unreadable, "Nie można otworzyć pliku faktury.", viewUrl: viewUrl)
    case .failure(.tooLarge(let size)):
        let megabytes = String(format: "%.1f", Double(size) / 1_048_576).replacingOccurrences(of: ".", with: ",")
        return fail(.tooLarge, "Plik faktury jest za duży do podglądu (\(megabytes) MB, limit 5 MB).", viewUrl: viewUrl, fileURL: fileURL)
    }

    do {
        try verifyInvoiceHash(bytes, ksefNumber: ref.ksefNumber, expected: entry.invoiceHash)
    } catch {
        return fail(.hash, "Plik faktury ma inny skrót SHA-256 niż zapisany przy pobraniu — podgląd wyłączony.", viewUrl: viewUrl, fileURL: fileURL)
    }

    let facts = InvoiceFacts(
        ksefNumber: ref.ksefNumber, issueDate: entry.issueDate, invoiceNumber: entry.invoiceNumber,
        permanentStorageDate: entry.permanentStorageDate, viewUrl: viewUrl, fileURL: fileURL
    )
    switch invoiceDocument(xml: bytes, facts: facts) {
    case .success(let document): return .document(document)
    case .failure(let failure): return fail(failure.kind, failure.text, viewUrl: viewUrl, fileURL: fileURL)
    }
}

/// The URL is never parsed for values: it must equal a link recomputed from an index entry.
public func invoiceRef(forViewUrl url: URL, settings: Settings) -> InvoiceRef? {
    guard KsefLink.isAllowed(url),
        let entries = try? readIndex(dataDir: URL(fileURLWithPath: settings.dataDir), truncate: false)
    else { return nil }
    let match = entries.first {
        invoiceViewUrl(settings.environment, sellerNip: $0.sellerNip, issueDate: $0.issueDate, invoiceHash: $0.invoiceHash) == url.absoluteString
    }
    return match.map { InvoiceRef(side: .purchase, ksefNumber: $0.ksefNumber, knownViewUrl: url) }
}

/// A notification click can arrive before the window presenter exists (a click that launches the app): the last one is kept
/// and handed out by `ready()`; a click is dropped only when a later one replaces it.
public struct PendingInvoiceRefs: Sendable {
    private var pending: [InvoiceRef]?
    private var isReady = false

    public init() {}

    /// The refs to show now, or nil when they were kept for `ready()`.
    public mutating func receive(_ refs: [InvoiceRef]) -> [InvoiceRef]? {
        guard isReady else {
            pending = refs
            return nil
        }
        return refs
    }

    public mutating func ready() -> [InvoiceRef]? {
        isReady = true
        defer { pending = nil }
        return pending
    }
}
