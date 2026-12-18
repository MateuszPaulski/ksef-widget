import Foundation

struct WidgetInvoice: Equatable {
    let ksefNumber: String
    let seller: String
    let sellerNip: String?
    let invoiceNumber: String
    let amount: String
    let issueDate: String
    let savedAt: String
    let viewUrl: String
}

struct WidgetSnapshot: Equatable {
    let updatedAt: String
    let status: RunStatus
    let reason: String?
    let failureKey: String?
    let today: String
    let savedToday: Int
    let invoices: [WidgetInvoice]
    let yearSummary: YearSummaryLine?
    let credentialNotice: String?
    let credentialExpired: Bool
}

func widgetInvoice(_ entry: IndexEntry, _ environment: KsefEnvironment) -> WidgetInvoice {
    WidgetInvoice(
        ksefNumber: entry.ksefNumber,
        seller: sellerDisplayName(entry.sellerName ?? "", nip: entry.sellerNip, limit: 200),
        sellerNip: entry.sellerNip,
        invoiceNumber: entry.invoiceNumber,
        amount: formatAmount(entry.grossAmount, entry.currency),
        issueDate: entry.issueDate,
        savedAt: entry.savedAt,
        viewUrl: invoiceViewUrl(environment, sellerNip: entry.sellerNip, issueDate: entry.issueDate, invoiceHash: entry.invoiceHash)
    )
}

/// `invoices` are in index order, oldest first.
func buildSnapshot(
    status: RunStatus, reason: String?, failureKey: String?, invoices: [WidgetInvoice], now: Date, yearSummary: YearSummaryLine? = nil,
    credentialNotice: String? = nil, credentialExpired: Bool = false, savedToday carriedSavedToday: Int? = nil,
    limit: Int = defaultVisibleInvoices
) -> WidgetSnapshot {
    let today = warsawDay(now)
    let savedToday = carriedSavedToday ?? invoices.filter { invoice in
        KsefTime.millis(invoice.savedAt).map { warsawDay(KsefTime.date(millis: $0)) == today } ?? false
    }.count
    return WidgetSnapshot(
        updatedAt: KsefTime.iso(now), status: status, reason: reason, failureKey: failureKey, today: today,
        savedToday: savedToday, invoices: Array(invoices.suffix(clampedVisibleInvoices(limit)).reversed()), yearSummary: yearSummary,
        credentialNotice: credentialNotice, credentialExpired: credentialExpired
    )
}

extension WidgetSnapshot {
    fileprivate var json: JSONValue {
        var fields: [(String, JSONValue)] = [("updatedAt", .string(updatedAt)), ("status", .string(status.rawValue))]
        if let reason { fields.append(("reason", .string(reason))) }
        if let failureKey { fields.append(("failureKey", .string(failureKey))) }
        fields.append(("today", .string(today)))
        fields.append(("savedToday", .number(Double(savedToday))))
        fields.append(("invoices", .array(invoices.map { invoice in
            var members: [(String, JSONValue)] = [("ksefNumber", .string(invoice.ksefNumber)), ("seller", .string(invoice.seller))]
            if let sellerNip = invoice.sellerNip { members.append(("sellerNip", .string(sellerNip))) }
            members += [
                ("invoiceNumber", .string(invoice.invoiceNumber)),
                ("amount", .string(invoice.amount)),
                ("issueDate", .string(invoice.issueDate)),
                ("savedAt", .string(invoice.savedAt)),
                ("viewUrl", .string(invoice.viewUrl)),
            ]
            return .object(members)
        })))
        if let yearSummary {
            fields.append(("yearSummary", .object([("text", .string(yearSummary.text)), ("warning", .bool(yearSummary.warning))])))
        }
        if let credentialNotice { fields.append(("credentialNotice", .string(credentialNotice))) }
        if credentialExpired { fields.append(("credentialExpired", .bool(true))) }
        return .object(fields)
    }
}

func writeSnapshot(_ snapshot: WidgetSnapshot, to url: URL) throws {
    try writePrivately(Data((snapshot.json.pretty() + "\n").utf8), to: url)
}

func readSnapshotObject(_ url: URL) -> [String: Any]? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

/// A missing, unreadable or malformed file, or one without a `failureKey`, counts as "no previous failure".
func readPreviousFailure(_ url: URL) -> (failureKey: String, today: String)? {
    guard let object = readSnapshotObject(url),
          object["status"] as? String == "failed",
          let failureKey = object["failureKey"] as? String,
          let today = object["today"] as? String
    else { return nil }
    return (failureKey, today)
}

/// The whole snapshot on disk, rows in the order written (newest first). Nil unless every required field is present and
/// typed, and every optional one that is present is typed too: the caller writes it back, so nothing may be dropped silently.
func readSnapshot(_ url: URL) -> WidgetSnapshot? {
    guard let object = readSnapshotObject(url),
          let updatedAt = object["updatedAt"] as? String, KsefTime.millis(updatedAt) != nil,
          let status = (object["status"] as? String).flatMap(RunStatus.init(rawValue:)),
          let today = object["today"] as? String, let savedToday = object["savedToday"] as? Int,
          let rows = object["invoices"] as? [Any]
    else { return nil }
    func optional<T>(_ key: String, _ type: T.Type) -> (valid: Bool, value: T?) {
        guard let raw = object[key] else { return (true, nil) }
        return (raw is T, raw as? T)
    }
    let reason = optional("reason", String.self)
    let failureKey = optional("failureKey", String.self)
    let notice = optional("credentialNotice", String.self)
    let expired = optional("credentialExpired", Bool.self)
    let summaryFields = optional("yearSummary", [String: Any].self)
    var summary: YearSummaryLine?
    if let fields = summaryFields.value {
        guard let text = fields["text"] as? String, let warning = fields["warning"] as? Bool else { return nil }
        summary = YearSummaryLine(text: text, warning: warning)
    }
    guard reason.valid, failureKey.valid, notice.valid, expired.valid, summaryFields.valid else { return nil }
    return WidgetSnapshot(
        updatedAt: updatedAt, status: status, reason: reason.value, failureKey: failureKey.value, today: today, savedToday: savedToday,
        invoices: rows.compactMap { ($0 as? [String: Any]).flatMap(previousInvoice) }, yearSummary: summary,
        credentialNotice: notice.value, credentialExpired: expired.value ?? false
    )
}

/// Rebuilds the rows of the snapshot at `url` from the index for `settings.visibleInvoiceCount`, without a run. Every other
/// field, `updatedAt` included, is kept: the schedule and the stale banner must still see the last run. False, with
/// nothing written, when the snapshot or the index cannot be read.
@discardableResult
public func rewriteSnapshotRows(at url: URL, settings: Settings, log: @Sendable (String) -> Void) -> Bool {
    guard let old = readSnapshot(url) else {
        log("snapshot rows not rewritten: the snapshot cannot be read")
        return false
    }
    do {
        // An absent index is an unreadable folder (say, an unmounted volume), not an empty one: keep the rows on disk.
        guard let index = try readIndexLines(dataDir: URL(fileURLWithPath: settings.dataDir), truncate: false)?.items else {
            log("snapshot rows not rewritten: the index cannot be read")
            return false
        }
        let rows = index.suffix(settings.visibleInvoiceCount).reversed().map { widgetInvoice($0, settings.environment) }
        try writeSnapshot(
            WidgetSnapshot(
                updatedAt: old.updatedAt, status: old.status, reason: old.reason, failureKey: old.failureKey, today: old.today,
                savedToday: old.savedToday, invoices: Array(rows), yearSummary: old.yearSummary, credentialNotice: old.credentialNotice,
                credentialExpired: old.credentialExpired
            ),
            to: url
        )
        log("snapshot rows rewritten count=\(rows.count)")
        return true
    } catch {
        log("snapshot rows not rewritten: \(errorMessage(error))")
        return false
    }
}

struct PreviousRows {
    var invoices: [WidgetInvoice] = []
    var today: String?
    var savedToday: Int?
    var yearSummary: YearSummaryLine?
}

/// What a failure that never reached the invoice folder keeps from the snapshot on disk: its rows in index order (as
/// `buildSnapshot` takes them), its day and the count saved that day (the rows hold at most `visibleInvoicesRange.upperBound`) and the
/// year summary. A missing or malformed file, field or row yields nothing for it.
func readPreviousRows(_ url: URL) -> PreviousRows {
    guard let object = readSnapshotObject(url) else { return PreviousRows() }
    let invoices = (object["invoices"] as? [Any] ?? []).compactMap { ($0 as? [String: Any]).flatMap(previousInvoice) }
    let summary = (object["yearSummary"] as? [String: Any]).flatMap { fields -> YearSummaryLine? in
        guard let text = fields["text"] as? String, let warning = fields["warning"] as? Bool else { return nil }
        return YearSummaryLine(text: text, warning: warning)
    }
    return PreviousRows(
        invoices: invoices.reversed(), today: object["today"] as? String, savedToday: object["savedToday"] as? Int,
        yearSummary: summary
    )
}

private func previousInvoice(_ fields: [String: Any]) -> WidgetInvoice? {
    guard let ksefNumber = fields["ksefNumber"] as? String, let seller = fields["seller"] as? String,
          let amount = fields["amount"] as? String, let issueDate = fields["issueDate"] as? String,
          let viewUrl = fields["viewUrl"] as? String
    else { return nil }
    return WidgetInvoice(
        ksefNumber: ksefNumber, seller: seller, sellerNip: fields["sellerNip"] as? String,
        invoiceNumber: fields["invoiceNumber"] as? String ?? "", amount: amount, issueDate: issueDate,
        savedAt: fields["savedAt"] as? String ?? "", viewUrl: viewUrl
    )
}
