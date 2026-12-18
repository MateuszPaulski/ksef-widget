import Foundation

private let missingCredentialInputs = "Wybierz certyfikat i klucz oraz wpisz hasło klucza."

public struct SettingsDraft: Sendable {
    public var nip: String
    public var environment: KsefEnvironment
    public var startDate: String
    public var dataDir: String
    public var certificate: URL?
    public var key: URL?
    public var password: String
    public var vatPeriod: VatPeriod
    public var ryczaltRate: String
    /// Nil keeps the previous value.
    public var visibleInvoices: Int?

    public init(
        nip: String, environment: KsefEnvironment, startDate: String, dataDir: String,
        certificate: URL?, key: URL?, password: String, vatPeriod: VatPeriod = .monthly, ryczaltRate: String = "",
        visibleInvoices: Int? = nil
    ) {
        self.nip = nip
        self.environment = environment
        self.startDate = startDate
        self.dataDir = dataDir
        self.certificate = certificate
        self.key = key
        self.password = password
        self.vatPeriod = vatPeriod
        self.ryczaltRate = ryczaltRate
        self.visibleInvoices = visibleInvoices
    }

    public var includesCredentials: Bool { certificate != nil || key != nil || !password.isEmpty }
}

/// The save flow of the settings window. With new credentials the order is: validate the pair, create the data folder,
/// stage the files, write `settings.json` unverified, save the password, rename the files into place. A failure at any
/// step leaves the old credentials working and `verified` false (or unchanged when nothing was written yet).
public func saveSettings(
    _ draft: SettingsDraft, previous: Settings?, paths: AppPaths, secrets: SecretStore, today: Date
) throws -> Settings {
    let permille = try ryczaltRatePermille(fromText: draft.ryczaltRate)
    var settings = previous ?? Settings(
        nip: draft.nip, environment: draft.environment, startDate: draft.startDate, dataDir: draft.dataDir, verified: false
    )
    settings.nip = draft.nip
    settings.environment = draft.environment
    settings.startDate = draft.startDate
    settings.dataDir = draft.dataDir
    settings.verified = false
    settings.vatPeriod = draft.vatPeriod
    settings.ryczaltRatePermille = permille
    if let count = draft.visibleInvoices { settings.visibleInvoices = clampedVisibleInvoices(count) }
    try settings.validate(today: today)
    let createDataDir = { try FileManager.default.createDirectory(at: URL(fileURLWithPath: draft.dataDir), withIntermediateDirectories: true) }

    if draft.includesCredentials {
        guard let certificate = draft.certificate, let key = draft.key, !draft.password.isEmpty else {
            throw KsefError(missingCredentialInputs)
        }
        try installCredentials(
            certificate: certificate, key: key, password: draft.password, paths: paths, secrets: secrets,
            beforeStaging: createDataDir, beforeKeychain: { [settings] in try SettingsFile.save(settings, to: paths.settings) }
        )
        return settings
    }

    let fileManager = FileManager.default
    guard fileManager.fileExists(atPath: paths.certificate.path), fileManager.fileExists(atPath: paths.key.path) else {
        throw KsefError(missingCredentialInputs)
    }
    try createDataDir()
    if let previous, previous.verified, previous.nip == draft.nip, previous.environment == draft.environment {
        settings.verified = true
    }
    try SettingsFile.save(settings, to: paths.settings)
    return settings
}

/// True when Zapisz must rewrite the snapshot's rows: a previous settings file existed, the saved settings are verified, the
/// NIP, environment and folder are unchanged, and the effective count changed. Unverified settings were never accepted by
/// a run, so their environment's links must not reach the rows.
public func snapshotRowsNeedRewrite(previous: Settings?, saved: Settings) -> Bool {
    guard let previous else { return false }
    return saved.verified && previous.nip == saved.nip && previous.environment == saved.environment && previous.dataDir == saved.dataDir
        && previous.visibleInvoiceCount != saved.visibleInvoiceCount
}

/// UTC midnight of `text`: the same Warsaw calendar day in winter and summer time.
public func startDate(fromText text: String) -> Date? {
    KsefTime.millis("\(text)T00:00:00Z").map(KsefTime.date(millis:))
}

public func startDateText(_ date: Date) -> String { warsawDay(date) }

/// The UTC day, not the Warsaw one: a sync starts at `<date>T00:00:00Z` and KSeF rejects a `from` in the future.
public func defaultStartDateText(now: Date) -> String { String(KsefTime.iso(now).prefix(10)) }

public func connectionCheckResult(_ summary: RunSummary) -> (text: String, isError: Bool) {
    if summary.status == .failed { return ("Błąd: \(summary.reason ?? "nieznany błąd")", true) }
    guard let counts = summary.checked else { return ("Połączenie działa.", false) }
    return ("Połączenie działa. Faktury w pierwszym oknie: \(counts.listed), jeszcze niezapisane: \(counts.notSaved).", false)
}
