import Foundation

let snapshotInvoices = 8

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
    credentialNotice: String? = nil, credentialExpired: Bool = false, savedToday carriedSavedToday: Int? = nil
) -> WidgetSnapshot {
    let today = warsawDay(now)
    let savedToday = carriedSavedToday ?? invoices.filter { invoice in
        KsefTime.millis(invoice.savedAt).map { warsawDay(KsefTime.date(millis: $0)) == today } ?? false
    }.count
    return WidgetSnapshot(
        updatedAt: KsefTime.iso(now), status: status, reason: reason, failureKey: failureKey, today: today,
        savedToday: savedToday, invoices: Array(invoices.suffix(snapshotInvoices).reversed()), yearSummary: yearSummary,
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

struct PreviousRows {
    var invoices: [WidgetInvoice] = []
    var today: String?
    var savedToday: Int?
    var yearSummary: YearSummaryLine?
    var credentialNotice: String?
    var credentialExpired = false
}

/// What a failure that never reached the invoice folder keeps from the snapshot on disk: its rows in index order (as
/// `buildSnapshot` takes them), its day and the count saved that day (the rows hold at most `snapshotInvoices`), the
/// year summary and the credential notice. A missing or malformed file, field or row yields nothing for it.
func readPreviousRows(_ url: URL) -> PreviousRows {
    guard let object = readSnapshotObject(url) else { return PreviousRows() }
    let invoices = (object["invoices"] as? [Any] ?? []).compactMap { ($0 as? [String: Any]).flatMap(previousInvoice) }
    let summary = (object["yearSummary"] as? [String: Any]).flatMap { fields -> YearSummaryLine? in
        guard let text = fields["text"] as? String, let warning = fields["warning"] as? Bool else { return nil }
        return YearSummaryLine(text: text, warning: warning)
    }
    return PreviousRows(
        invoices: invoices.reversed(), today: object["today"] as? String, savedToday: object["savedToday"] as? Int,
        yearSummary: summary, credentialNotice: object["credentialNotice"] as? String,
        credentialExpired: object["credentialExpired"] as? Bool ?? false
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
