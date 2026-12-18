import Foundation

public enum VatPeriod: String, Codable, Sendable {
    case monthly, quarterly
}

public let defaultVisibleInvoices = 8
public let visibleInvoicesRange = 1...20

func clampedVisibleInvoices(_ value: Int?) -> Int {
    min(max(value ?? defaultVisibleInvoices, visibleInvoicesRange.lowerBound), visibleInvoicesRange.upperBound)
}

/// Every key but `visibleInvoices` is strict. That one is read leniently (anything that is not an `Int` counts as missing, as
/// the recovery keys of `State` do): it is a cosmetic count, and a hand-edited value must cost the count, never every run.
public struct Settings: Codable, Equatable, Sendable {
    public var nip: String
    public var environment: KsefEnvironment
    public var startDate: String  // YYYY-MM-DD
    public var dataDir: String
    public var verified: Bool
    public var vatPeriod: VatPeriod?
    public var ryczaltRatePermille: Int?
    public var visibleInvoices: Int?

    private enum CodingKeys: String, CodingKey {
        case nip, environment, startDate, dataDir, verified, vatPeriod, ryczaltRatePermille, visibleInvoices
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        nip = try container.decode(String.self, forKey: .nip)
        environment = try container.decode(KsefEnvironment.self, forKey: .environment)
        startDate = try container.decode(String.self, forKey: .startDate)
        dataDir = try container.decode(String.self, forKey: .dataDir)
        verified = try container.decode(Bool.self, forKey: .verified)
        vatPeriod = try container.decodeIfPresent(VatPeriod.self, forKey: .vatPeriod)
        ryczaltRatePermille = try container.decodeIfPresent(Int.self, forKey: .ryczaltRatePermille)
        visibleInvoices = (try? container.decodeIfPresent(Int.self, forKey: .visibleInvoices)) ?? nil
    }

    /// `visibleInvoices` clamped to `visibleInvoicesRange`; 8 when missing.
    public var visibleInvoiceCount: Int { clampedVisibleInvoices(visibleInvoices) }

    public init(
        nip: String, environment: KsefEnvironment, startDate: String, dataDir: String, verified: Bool,
        vatPeriod: VatPeriod? = nil, ryczaltRatePermille: Int? = nil, visibleInvoices: Int? = nil
    ) {
        self.nip = nip
        self.environment = environment
        self.startDate = startDate
        self.dataDir = dataDir
        self.verified = verified
        self.vatPeriod = vatPeriod
        self.ryczaltRatePermille = ryczaltRatePermille
        self.visibleInvoices = visibleInvoices
    }
}

private let ryczaltRateMessage = "Stawka ryczałtu: wpisz liczbę od 0,1 do 100, np. 12 lub 8,5."
private let ryczaltPermilleRange = 1...1000

/// Nil for an empty field. Accepts `12`, `8,5`, `8.5`, `12 %`: one optional decimal, from 0,1 to 100.
public func ryczaltRatePermille(fromText text: String) throws -> Int? {
    var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if body.isEmpty { return nil }
    if body.hasSuffix("%") { body = String(body.dropLast()).trimmingCharacters(in: .whitespaces) }
    let parts = body.split(omittingEmptySubsequences: false) { $0 == "," || $0 == "." }
    guard parts.count <= 2, let whole = asciiDigits(String(parts[0])), (1...3).contains(whole.count) else { throw KsefError(ryczaltRateMessage) }
    var tenths = 0
    if parts.count == 2 {
        guard let fraction = asciiDigits(String(parts[1])), fraction.count == 1 else { throw KsefError(ryczaltRateMessage) }
        tenths = fraction[0]
    }
    let permille = whole.reduce(0) { $0 * 10 + $1 } * 10 + tenths
    guard ryczaltPermilleRange.contains(permille) else { throw KsefError(ryczaltRateMessage) }
    return permille
}

public func ryczaltRateText(_ permille: Int) -> String {
    permille % 10 == 0 ? "\(permille / 10)" : "\(permille / 10),\(permille % 10)"
}

private let nipWeights = [6, 5, 7, 2, 3, 4, 5, 6, 7]

/// ASCII digits only: Swift's `isNumber` and regex `\d` also accept other scripts.
private func asciiDigits(_ text: String) -> [Int]? {
    let bytes = Array(text.utf8)
    return bytes.allSatisfy { (48...57).contains($0) } ? bytes.map { Int($0) - 48 } : nil
}

func isValidNip(_ nip: String) -> Bool {
    // The OpenAPI pattern: first digit 1-9, digits 2-3 not both 0.
    guard let digits = asciiDigits(nip), digits.count == 10, digits[0] != 0, !(digits[1] == 0 && digits[2] == 0) else { return false }
    let sum = zip(nipWeights, digits).reduce(0) { $0 + $1.0 * $1.1 }
    return sum % 11 == digits[9]
}

private func isValidStartDate(_ value: String, today: Date) -> Bool {
    let parts = value.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.map(\.count) == [4, 2, 2], parts.allSatisfy({ asciiDigits(String($0)) != nil }),
          let millis = KsefTime.millis("\(value)T00:00:00Z")
    else { return false }
    // KsefTime accepts day 31 of any month; a real date survives the round trip.
    let normalized = KsefTime.iso(millis: millis).prefix(10)
    return normalized == value && value <= KsefTime.iso(today).prefix(10)
}

extension Settings {
    func validate(today: Date) throws {
        guard isValidNip(nip) else { throw KsefError("NIP musi mieć 10 cyfr i poprawną sumę kontrolną") }
        guard isValidStartDate(startDate, today: today) else {
            throw KsefError("Data początkowa musi mieć format RRRR-MM-DD i nie może być z przyszłości")
        }
        guard dataDir.hasPrefix("/") else { throw KsefError("Folder faktur musi być ścieżką bezwzględną") }
        if let ryczaltRatePermille, !ryczaltPermilleRange.contains(ryczaltRatePermille) { throw KsefError(ryczaltRateMessage) }
    }
}

public enum SettingsFile {
    /// Nil when the file does not exist; a file that exists but is unusable throws.
    public static func load(_ url: URL) throws -> Settings? {
        guard let data = try readIfExists(url) else { return nil }
        let settings: Settings
        do {
            settings = try JSONDecoder().decode(Settings.self, from: data)
            try settings.validate(today: Date())
        } catch {
            throw KsefError("Uszkodzony plik ustawień: \(errorMessage(error))")
        }
        return settings
    }

    public static func save(_ settings: Settings, to url: URL) throws {
        var fields: [(String, JSONValue)] = [
            ("nip", .string(settings.nip)),
            ("environment", .string(settings.environment.rawValue)),
            ("startDate", .string(settings.startDate)),
            ("dataDir", .string(settings.dataDir)),
            ("verified", .bool(settings.verified)),
        ]
        if let vatPeriod = settings.vatPeriod { fields.append(("vatPeriod", .string(vatPeriod.rawValue))) }
        if let permille = settings.ryczaltRatePermille { fields.append(("ryczaltRatePermille", .number(Double(permille)))) }
        if settings.visibleInvoices != nil { fields.append(("visibleInvoices", .number(Double(settings.visibleInvoiceCount)))) }
        let json = JSONValue.object(fields)
        try writePrivately(Data((json.pretty() + "\n").utf8), to: url)
    }
}
