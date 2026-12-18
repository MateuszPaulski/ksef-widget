import Foundation

nonisolated(unsafe) private let elementNamePattern = /[A-Za-z0-9_]{1,40}/
nonisolated(unsafe) private let schemaCodePattern = /[A-Za-z0-9 ()_.\-]{1,20}/

public enum InvoiceSectionStyle: Sendable { case plain, ksef, issuer }

public struct InvoiceField: Equatable, Sendable {
    public let label: String
    public let value: String
    public let monospaced: Bool
}

public struct InvoiceSection: Equatable, Sendable {
    public let title: String
    public let fields: [InvoiceField]
    public let style: InvoiceSectionStyle
}

public struct InvoiceLine: Equatable, Sendable, Identifiable {
    /// Position, 0-based.
    public let id: Int
    public let number, name: String
    public let details: String?
    public let quantity, unit, unitPrice, discount, rate, value: String
    public let beforeCorrection: Bool
}

public struct InvoiceVatRow: Equatable, Sendable {
    public let label, net, vat: String
    public let vatPln: String?
}

public struct InvoiceDocument: Equatable, Sendable {
    public let title: String
    public let notices: [SummaryNotice]
    public let head: [InvoiceSection]
    public let grossBased: Bool
    public let lines: [InvoiceLine]
    public let orderLines: [InvoiceLine]
    public let vatCurrency: String
    public let vatTitle: String
    public let vatRows: [InvoiceVatRow]
    public let showsPlnVat: Bool
    public let total: [InvoiceField]
    public let tail: [InvoiceSection]
    public let viewUrl: URL?
    public let fileURL: URL
    public let ksefNumber: String
    public let issueDate: String
    public let invoiceNumber: String
}

/// What the index and the file location say about the invoice; none of it comes from the XML.
public struct InvoiceFacts: Sendable {
    public let ksefNumber, issueDate, invoiceNumber, permanentStorageDate: String
    public let viewUrl: URL?
    public let fileURL: URL

    public init(
        ksefNumber: String, issueDate: String, invoiceNumber: String, permanentStorageDate: String, viewUrl: URL?, fileURL: URL
    ) {
        self.ksefNumber = ksefNumber
        self.issueDate = issueDate
        self.invoiceNumber = invoiceNumber
        self.permanentStorageDate = permanentStorageDate
        self.viewUrl = viewUrl
        self.fileURL = fileURL
    }
}

/// `noticed` carries the Polish name the not-shown notice lists.
enum ElementUse: Equatable {
    case read, silent
    case noticed(String)
}

private let attachmentName = "załącznik"

private func container(
    _ path: String, read: String, silent: String = "", noticed: [String: String] = [:]
) -> (String, [String: ElementUse]) {
    var uses: [String: ElementUse] = [:]
    for name in read.split(whereSeparator: \.isWhitespace) { uses[String(name)] = .read }
    for name in silent.split(whereSeparator: \.isWhitespace) { uses[String(name)] = .silent }
    for (name, label) in noticed { uses[name] = .noticed(label) }
    return (path, uses)
}

/// Every child of every container the builder enters (spec appendix A.1). A child missing here is unknown and is named in the notice.
private let invoiceContainers: [(String, [String: ElementUse])] = [
    container(
        "Faktura",
        read: "Naglowek Podmiot1 Podmiot2 Podmiot3 Fa Stopka",
        noticed: ["PodmiotUpowazniony": "podmiot upoważniony", "Zalacznik": "załącznik"]
    ),
    container(
        "Faktura/Fa",
        read: """
            KodWaluty P_1 P_1M P_2 WZ P_6 OkresFa P_13_1 P_14_1 P_14_1W P_13_2 P_14_2 P_14_2W P_13_3 P_14_3
            P_14_3W P_13_4 P_14_4 P_14_4W P_13_5 P_14_5 P_13_6_1 P_13_6_2 P_13_6_3 P_13_7 P_13_8 P_13_9 P_13_10
            P_13_11 P_15 KursWalutyZ Adnotacje RodzajFaktury PrzyczynaKorekty TypKorekty DaneFaKorygowanej
            OkresFaKorygowanej NrFaKorygowany P_15ZK KursWalutyZK FP TP DodatkowyOpis FakturaZaliczkowa FaWiersz
            Rozliczenie Platnosc WarunkiTransakcji Zamowienie
            """,
        silent: "ZwrotAkcyzy",
        noticed: [
            "Podmiot1K": "sprzedawca przed korektą",
            "Podmiot2K": "nabywca przed korektą",
            "ZaliczkaCzesciowa": "zaliczki częściowe",
        ]
    ),
    container("Faktura/Fa/Adnotacje", read: "P_16 P_17 P_18 P_18A Zwolnienie NoweSrodkiTransportu P_23 PMarzy"),
    container(
        "Faktura/Fa/Adnotacje/NoweSrodkiTransportu",
        read: "P_22 P_42_5",
        silent: "P_22N",
        noticed: ["NowySrodekTransportu": "nowe środki transportu"]
    ),
    container(
        "Faktura/Fa/Adnotacje/PMarzy",
        read: "P_PMarzy P_PMarzy_2 P_PMarzy_3_1 P_PMarzy_3_2 P_PMarzy_3_3",
        silent: "P_PMarzyN"
    ),
    container("Faktura/Fa/Adnotacje/Zwolnienie", read: "P_19 P_19A P_19B P_19C", silent: "P_19N"),
    container(
        "Faktura/Fa/DaneFaKorygowanej",
        read: "DataWystFaKorygowanej NrFaKorygowanej NrKSeFFaKorygowanej NrKSeFN",
        silent: "NrKSeF"
    ),
    container("Faktura/Fa/DodatkowyOpis", read: "NrWiersza Klucz Wartosc"),
    container(
        "Faktura/Fa/FaWiersz",
        read: """
            NrWierszaFa P_6A P_7 Indeks GTIN PKWiU CN PKOB P_8A P_8B P_9A P_9B P_10 P_11 P_11A P_11Vat P_12
            P_12_XII P_12_Zal_15 KwotaAkcyzy GTU Procedura KursWaluty StanPrzed
            """,
        silent: "UU_ID"
    ),
    container("Faktura/Fa/FakturaZaliczkowa", read: "NrFaZaliczkowej NrKSeFFaZaliczkowej", silent: "NrKSeFZN"),
    container("Faktura/Fa/OkresFa", read: "P_6_Od P_6_Do"),
    container(
        "Faktura/Fa/Platnosc",
        read: """
            Zaplacono DataZaplaty ZnacznikZaplatyCzesciowej ZaplataCzesciowa TerminPlatnosci FormaPlatnosci
            OpisPlatnosci RachunekBankowy RachunekBankowyFaktora Skonto LinkDoPlatnosci IPKSeF
            """,
        silent: "PlatnoscInna"
    ),
    container("Faktura/Fa/Platnosc/RachunekBankowy", read: "NrRB SWIFT NazwaBanku OpisRachunku", silent: "RachunekWlasnyBanku"),
    container(
        "Faktura/Fa/Platnosc/RachunekBankowyFaktora",
        read: "NrRB SWIFT NazwaBanku OpisRachunku",
        silent: "RachunekWlasnyBanku"
    ),
    container("Faktura/Fa/Platnosc/Skonto", read: "WarunkiSkonta WysokoscSkonta"),
    container("Faktura/Fa/Platnosc/TerminPlatnosci", read: "Termin TerminOpis"),
    container("Faktura/Fa/Platnosc/TerminPlatnosci/TerminOpis", read: "Ilosc Jednostka ZdarzeniePoczatkowe"),
    container(
        "Faktura/Fa/Platnosc/ZaplataCzesciowa",
        read: "KwotaZaplatyCzesciowej DataZaplatyCzesciowej FormaPlatnosci OpisPlatnosci",
        silent: "PlatnoscInna"
    ),
    container("Faktura/Fa/Rozliczenie", read: "Obciazenia SumaObciazen Odliczenia SumaOdliczen DoZaplaty DoRozliczenia"),
    container("Faktura/Fa/Rozliczenie/Obciazenia", read: "Kwota Powod"),
    container("Faktura/Fa/Rozliczenie/Odliczenia", read: "Kwota Powod"),
    container(
        "Faktura/Fa/WarunkiTransakcji",
        read: """
            Umowy Zamowienia NrPartiiTowaru WarunkiDostawy KursUmowny WalutaUmowna PodmiotPosredniczacy
            """,
        noticed: ["Transport": "transport"]
    ),
    container("Faktura/Fa/WarunkiTransakcji/Umowy", read: "DataUmowy NrUmowy"),
    container("Faktura/Fa/WarunkiTransakcji/Zamowienia", read: "DataZamowienia NrZamowienia"),
    container("Faktura/Fa/Zamowienie", read: "WartoscZamowienia ZamowienieWiersz"),
    container(
        "Faktura/Fa/Zamowienie/ZamowienieWiersz",
        read: """
            NrWierszaZam P_7Z IndeksZ GTINZ PKWiUZ CNZ PKOBZ P_8AZ P_8BZ P_9AZ P_11NettoZ P_11VatZ P_12Z
            P_12Z_XII P_12Z_Zal_15 GTUZ ProceduraZ KwotaAkcyzyZ StanPrzedZ
            """,
        silent: "UU_IDZ"
    ),
    container("Faktura/Naglowek", read: "KodFormularza DataWytworzeniaFa SystemInfo", silent: "WariantFormularza"),
    container(
        "Faktura/Podmiot1",
        read: """
            PrefiksPodatnika NrEORI DaneIdentyfikacyjne Adres AdresKoresp DaneKontaktowe StatusInfoPodatnika
            """
    ),
    container("Faktura/Podmiot1/Adres", read: "KodKraju AdresL1 AdresL2", silent: "GLN"),
    container("Faktura/Podmiot1/AdresKoresp", read: "KodKraju AdresL1 AdresL2", silent: "GLN"),
    container("Faktura/Podmiot1/DaneIdentyfikacyjne", read: "NIP Nazwa"),
    container("Faktura/Podmiot1/DaneKontaktowe", read: "Email Telefon"),
    container(
        "Faktura/Podmiot2",
        read: "NrEORI DaneIdentyfikacyjne Adres AdresKoresp DaneKontaktowe NrKlienta",
        silent: "IDNabywcy JST GV"
    ),
    container("Faktura/Podmiot2/Adres", read: "KodKraju AdresL1 AdresL2", silent: "GLN"),
    container("Faktura/Podmiot2/AdresKoresp", read: "KodKraju AdresL1 AdresL2", silent: "GLN"),
    container("Faktura/Podmiot2/DaneIdentyfikacyjne", read: "NIP KodUE NrVatUE KodKraju NrID BrakID Nazwa"),
    container("Faktura/Podmiot2/DaneKontaktowe", read: "Email Telefon"),
    container(
        "Faktura/Podmiot3",
        read: "NrEORI DaneIdentyfikacyjne Adres AdresKoresp DaneKontaktowe Rola OpisRoli Udzial NrKlienta",
        silent: "IDNabywcy RolaInna"
    ),
    container("Faktura/Podmiot3/Adres", read: "KodKraju AdresL1 AdresL2", silent: "GLN"),
    container("Faktura/Podmiot3/AdresKoresp", read: "KodKraju AdresL1 AdresL2", silent: "GLN"),
    container("Faktura/Podmiot3/DaneIdentyfikacyjne", read: "NIP IDWew KodUE NrVatUE KodKraju NrID BrakID Nazwa"),
    container("Faktura/Podmiot3/DaneKontaktowe", read: "Email Telefon"),
    container("Faktura/Stopka", read: "Informacje Rejestry"),
    container("Faktura/Stopka/Informacje", read: "StopkaFaktury"),
    container("Faktura/Stopka/Rejestry", read: "PelnaNazwa KRS REGON BDO"),
]

let invoiceElementUse: [String: [String: ElementUse]] = Dictionary(uniqueKeysWithValues: invoiceContainers)

private let rodzajTitles = [
    "VAT": "Faktura", "KOR": "Faktura korygująca", "ZAL": "Faktura zaliczkowa", "ROZ": "Faktura rozliczeniowa",
    "UPR": "Faktura uproszczona", "KOR_ZAL": "Faktura korygująca fakturę zaliczkową",
    "KOR_ROZ": "Faktura korygująca fakturę rozliczeniową",
]
private let totalLabels = [
    "KOR": "Kwota korekty", "ZAL": "Kwota zapłaty", "KOR_ZAL": "Kwota zapłaty",
    "ROZ": "Kwota pozostała do zapłaty", "KOR_ROZ": "Kwota pozostała do zapłaty",
]
private let paymentForms = [
    "1": "gotówka", "2": "karta", "3": "bon", "4": "czek", "5": "kredyt", "6": "przelew", "7": "płatność mobilna",
]
private let partyRoles = [
    "1": "Faktor", "2": "Odbiorca", "3": "Podmiot pierwotny", "4": "Dodatkowy nabywca", "5": "Wystawca faktury",
    "6": "Dokonujący płatności", "7": "JST — wystawca", "8": "JST — odbiorca", "9": "Członek grupy VAT — wystawca",
    "10": "Członek grupy VAT — odbiorca", "11": "Pracownik",
]
private let taxpayerStatuses = ["1": "w likwidacji", "2": "w restrukturyzacji", "3": "w upadłości", "4": "przedsiębiorstwo w spadku"]
private let correctionEffects = [
    "1": "w dacie ujęcia faktury pierwotnej", "2": "w dacie wystawienia faktury korygującej", "3": "w innej dacie",
]
private let plainRates = ["23", "22", "8", "7", "5", "4", "3"]
private let namedRates = ["0 KR": "0%", "0 WDT": "0% WDT", "0 EX": "0% eksport", "zw": "zw", "oo": "oo", "np I": "np I", "np II": "np II"]
private let vatRowKinds: [(suffix: String, label: String, hasVat: Bool, hasPln: Bool)] = [
    ("1", "23% lub 22%", true, true), ("2", "8% lub 7%", true, true), ("3", "5%", true, true),
    ("4", "ryczałt dla taksówek", true, true), ("5", "procedura OSS", true, false),
    ("6_1", "0% (kraj)", false, false), ("6_2", "0% (WDT)", false, false), ("6_3", "0% (eksport)", false, false),
    ("7", "zwolnione", false, false), ("8", "poza krajem", false, false), ("9", "usługi art. 100 ust. 1 pkt 4", false, false),
    ("10", "odwrotne obciążenie", false, false), ("11", "procedura marży", false, false),
]
private let marginKinds = [
    ("P_PMarzy_2", "procedura marży dla biur podróży"), ("P_PMarzy_3_1", "procedura marży — towary używane"),
    ("P_PMarzy_3_2", "procedura marży — dzieła sztuki"), ("P_PMarzy_3_3", "procedura marży — przedmioty kolekcjonerskie i antyki"),
]
private let entryCap = 50

/// A piece of a shown value: an issuer part is isolated whenever it shares the value with anything else.
private enum Part {
    case text(String), issuer(String)
}

private func composed(_ parts: [Part]) -> String {
    if parts.count == 1 {
        switch parts[0] {
        case .text(let text), .issuer(let text): return text
        }
    }
    return parts.map { part in
        switch part {
        case .text(let text): text
        case .issuer(let text): isolated(text)
        }
    }.joined()
}

private func joined(_ groups: [[Part]], _ separator: String) -> [Part] {
    var result: [Part] = []
    for group in groups where !group.isEmpty { result += (result.isEmpty ? [] : [.text(separator)]) + group }
    return result
}

private func tagged(_ prefix: String, _ parts: [Part]) -> [Part] { parts.isEmpty ? [] : [.text(prefix)] + parts }

private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

private func isNip(_ text: String) -> Bool { text.utf8.count == 10 && text.utf8.allSatisfy { (48...57).contains($0) } }

private func isUppercase(_ text: String, count: Int) -> Bool { text.utf8.count == count && text.utf8.allSatisfy { (65...90).contains($0) } }

private struct Fields {
    var items: [InvoiceField] = []

    mutating func add(_ label: String, _ parts: [Part], monospaced: Bool = false) {
        let value = composed(parts)
        if !value.isEmpty { items.append(InvoiceField(label: label, value: value, monospaced: monospaced)) }
    }
}

private func section(_ title: String, _ fields: Fields, _ style: InvoiceSectionStyle = .plain) -> InvoiceSection? {
    fields.items.isEmpty ? nil : InvoiceSection(title: title, fields: fields.items, style: style)
}

private extension XmlNode? {
    func child(_ name: String) -> XmlNode? { self?.child(name) }
    func children(_ name: String) -> [XmlNode] { self?.children(name) ?? [] }
}

private struct LineNames {
    let number, name, unit, quantity, price, value, vat, rate, rateOss, zal15, excise, gtu, procedure, before: String
    let index, gtin, pkwiu, cn, pkob: String
    let date, discount, exchangeRate: String?

    static func lines(gross: Bool) -> LineNames {
        LineNames(
            number: "NrWierszaFa", name: "P_7", unit: "P_8A", quantity: "P_8B", price: gross ? "P_9B" : "P_9A",
            value: gross ? "P_11A" : "P_11", vat: "P_11Vat", rate: "P_12", rateOss: "P_12_XII", zal15: "P_12_Zal_15",
            excise: "KwotaAkcyzy", gtu: "GTU", procedure: "Procedura", before: "StanPrzed", index: "Indeks", gtin: "GTIN",
            pkwiu: "PKWiU", cn: "CN", pkob: "PKOB", date: "P_6A", discount: "P_10", exchangeRate: "KursWaluty"
        )
    }

    static let orders = LineNames(
        number: "NrWierszaZam", name: "P_7Z", unit: "P_8AZ", quantity: "P_8BZ", price: "P_9AZ", value: "P_11NettoZ",
        vat: "P_11VatZ", rate: "P_12Z", rateOss: "P_12Z_XII", zal15: "P_12Z_Zal_15", excise: "KwotaAkcyzyZ", gtu: "GTUZ",
        procedure: "ProceduraZ", before: "StanPrzedZ", index: "IndeksZ", gtin: "GTINZ", pkwiu: "PKWiUZ", cn: "CNZ", pkob: "PKOBZ",
        date: nil, discount: nil, exchangeRate: nil
    )
}

/// Holds one name more than the notice lists, which is enough to tell that there are more.
private struct NotShownNames {
    static let listed = 10
    private(set) var list: [String] = []
    private var seen: Set<String> = []
    var isFull: Bool { list.count > Self.listed }

    mutating func add(_ name: String) {
        guard !isFull, seen.insert(name).inserted else { return }
        list.append(name)
    }
}

private enum PartyKind { case seller, buyer, third }

private final class Reader {
    let root: XmlNode
    let schema: InvoiceSchema
    let facts: InvoiceFacts
    var currency = ""
    var currencyPart: [Part] = []
    var invalid = false
    var cut = false
    var cappedSections: [String] = []

    init(root: XmlNode, schema: InvoiceSchema, facts: InvoiceFacts) {
        self.root = root
        self.schema = schema
        self.facts = facts
    }

    // MARK: Values

    func issuer(_ raw: String, _ limit: Int, truncated: Bool = false) -> [Part] {
        let shown = displayTextCut(raw, limit: limit)
        if shown.cut || truncated { cut = true }
        return shown.text.isEmpty ? [] : [.issuer(shown.text)]
    }

    func issuer(_ node: XmlNode?, _ limit: Int = 256) -> [Part] {
        guard let node else { return [] }
        return issuer(node.text, limit, truncated: node.textTruncated)
    }

    func code(_ node: XmlNode?, _ isValid: (String) -> Bool) -> [Part] {
        guard let node else { return [] }
        let raw = trimmed(node.text)
        return isValid(raw) ? [.text(raw)] : issuer(node, 50)
    }

    /// A value that fails its rule is shown as written, and the document says so.
    func formatted(_ node: XmlNode?, _ format: (String) -> String?) -> [Part] {
        guard let node else { return [] }
        let raw = trimmed(node.text)
        if let value = format(raw) { return [.text(value)] }
        let shown = displayText(raw, limit: 40)
        if shown.isEmpty { return [] }
        invalid = true
        return [.issuer(shown)]
    }

    func number(_ node: XmlNode?, _ minFractionDigits: Int, suffix: String = "") -> [Part] {
        formatted(node) { formatDecimal($0, minFractionDigits: minFractionDigits).map { $0 + suffix } }
    }

    func amount(_ node: XmlNode?) -> [Part] {
        let value = number(node, 2)
        guard case .text? = value.first, !currencyPart.isEmpty else { return value }
        return value + [.text(" ")] + currencyPart
    }

    func date(_ node: XmlNode?) -> [Part] { formatted(node, plainDate) }

    func dateTime(_ node: XmlNode?) -> [Part] { formatted(node, invoiceDateTime) }

    func label(_ node: XmlNode?, _ labels: [String: String]) -> [Part] {
        guard let node else { return [] }
        let raw = trimmed(node.text)
        return labels[raw].map { [.text($0)] } ?? issuer(node, 50)
    }

    func isOne(_ node: XmlNode?) -> Bool { node.map { trimmed($0.text) == "1" } ?? false }

    func capped(_ nodes: [XmlNode], _ section: String) -> [XmlNode] {
        if nodes.count > entryCap, !cappedSections.contains(section) { cappedSections.append(section) }
        return Array(nodes.prefix(entryCap))
    }

    // MARK: Unknown elements

    func scan(_ node: XmlNode, _ path: String, names: inout NotShownNames, hasAttachment: inout Bool) {
        let uses = invoiceElementUse[path] ?? [:]
        for child in node.children {
            switch child.namespace == node.namespace ? uses[child.name] : nil {
            case .read?:
                let childPath = path + "/" + child.name
                if invoiceElementUse[childPath] != nil { scan(child, childPath, names: &names, hasAttachment: &hasAttachment) }
            case .silent?:
                break
            case .noticed(let name)?:
                if name == attachmentName { hasAttachment = true } else { names.add(name) }
            case nil:
                if !names.isFull {
                    names.add(child.name.wholeMatch(of: elementNamePattern) == nil ? "nieznany element" : isolated(child.name))
                }
            }
        }
    }

    // MARK: Parties

    func address(_ label: String, _ node: XmlNode?, _ fields: inout Fields) {
        guard let node else { return }
        let country = trimmed(node.child("KodKraju")?.text ?? "") == "PL" ? [] : code(node.child("KodKraju"), { isUppercase($0, count: 2) })
        var next = label
        for line in [issuer(node.child("AdresL1"), 512), issuer(node.child("AdresL2"), 512), country] where !line.isEmpty {
            fields.add(next, line)
            next = ""
        }
    }

    func party(_ node: XmlNode?, _ kind: PartyKind) -> InvoiceSection? {
        let identity = node.child("DaneIdentyfikacyjne")
        let nip = code(identity.child("NIP"), isNip)
        var fields = Fields()
        let name = issuer(identity.child("Nazwa"), 512)
        switch kind {
        case .seller:
            let nipText = trimmed(identity.child("NIP")?.text ?? "")
            fields.add("Nazwa", name.isEmpty ? [.text(sellerDisplayName("", nip: nipText, limit: 512))] : name)
        case .buyer: fields.add("Nazwa", name.isEmpty ? [.text("Nabywca bez nazwy")] : name)
        case .third: fields.add("Nazwa", name.isEmpty ? [.text("Podmiot bez nazwy")] : name)
        }
        let prefix = kind == .seller ? code(node.child("PrefiksPodatnika"), { isUppercase($0, count: 2) }) : []
        fields.add("NIP", prefix + nip)
        if kind != .seller {
            let union = code(identity.child("KodUE"), { isUppercase($0, count: 2) })
            fields.add("Numer VAT UE", union + issuer(identity.child("NrVatUE"), 50))
            let country = code(identity.child("KodKraju"), { isUppercase($0, count: 2) })
            fields.add("Identyfikator podatkowy", joined([country, issuer(identity.child("NrID"), 50)], " "))
            if isOne(identity.child("BrakID")) { fields.add("Identyfikator", [.text("brak")]) }
        }
        if kind == .third { fields.add("Identyfikator wewnętrzny", issuer(identity.child("IDWew"), 50)) }
        fields.add("EORI", issuer(node.child("NrEORI")))
        address("Adres", node.child("Adres"), &fields)
        address("Adres korespondencyjny", node.child("AdresKoresp"), &fields)
        for contact in node.children("DaneKontaktowe") {
            fields.add("E-mail", issuer(contact.child("Email")))
            fields.add("Telefon", issuer(contact.child("Telefon")))
        }
        if kind == .seller { fields.add("Status", label(node.child("StatusInfoPodatnika"), taxpayerStatuses)) }
        if kind != .seller { fields.add("Numer klienta", issuer(node.child("NrKlienta"))) }
        if kind == .third {
            fields.add("Rola", label(node.child("Rola"), partyRoles))
            fields.add("Rola", issuer(node.child("OpisRoli")))
            fields.add("Udział", number(node.child("Udzial"), 0, suffix: "%"))
        }
        let title = switch kind {
        case .seller: "Sprzedawca"
        case .buyer: "Nabywca"
        case .third: "Podmiot trzeci"
        }
        return section(title, fields)
    }

    // MARK: Lines

    func rate(_ node: XmlNode, _ names: LineNames) -> String {
        let raw = trimmed(node.child(names.rate)?.text ?? "")
        if raw.isEmpty { return composed(number(node.child(names.rateOss), 0, suffix: "% (OSS)")) }
        if plainRates.contains(raw) { return raw + "%" }
        return namedRates[raw] ?? composed(issuer(raw, 256))
    }

    func line(_ node: XmlNode, id: Int, _ names: LineNames) -> InvoiceLine {
        func child(_ name: String?) -> XmlNode? { name.flatMap { node.child($0) } }
        let details: [[Part]] = [
            tagged("Indeks ", issuer(child(names.index), 50)), tagged("GTIN ", issuer(child(names.gtin), 50)),
            tagged("PKWiU ", issuer(child(names.pkwiu), 50)), tagged("CN ", issuer(child(names.cn), 50)),
            tagged("PKOB ", issuer(child(names.pkob), 50)), issuer(child(names.gtu), 50), issuer(child(names.procedure), 50),
            tagged("data ", date(child(names.date))), isOne(child(names.zal15)) ? [.text("zał. 15")] : [],
            tagged("VAT ", number(child(names.vat), 2)), tagged("akcyza ", number(child(names.excise), 2)),
            tagged("kurs ", number(child(names.exchangeRate), 0)),
        ]
        let text = composed(joined(details, " · "))
        return InvoiceLine(
            id: id, number: composed(issuer(child(names.number))), name: composed(issuer(child(names.name), 512)),
            details: text.isEmpty ? nil : text,
            quantity: composed(number(child(names.quantity), 0)), unit: composed(issuer(child(names.unit))),
            unitPrice: composed(number(child(names.price), 2)), discount: composed(number(child(names.discount), 2)),
            rate: rate(node, names), value: composed(number(child(names.value), 2)),
            beforeCorrection: isOne(child(names.before))
        )
    }

    // MARK: Sections

    func dates(_ fa: XmlNode?, kind: String) -> InvoiceSection? {
        var fields = Fields()
        fields.add("Data wystawienia", date(fa.child("P_1")))
        fields.add("Miejsce wystawienia", issuer(fa.child("P_1M")))
        let deliveryLabel = kind == "ZAL" || kind == "KOR_ZAL" ? "Data otrzymania zapłaty" : "Data dostawy lub wykonania usługi"
        fields.add(deliveryLabel, date(fa.child("P_6")))
        let period = fa.child("OkresFa")
        fields.add("Okres", joined([date(period.child("P_6_Od")), date(period.child("P_6_Do"))], " – "))
        let documents = capped(fa.children("WZ"), "Daty").map { issuer($0) }
        fields.add("Dokumenty WZ", joined(documents, ", "))
        return section("Daty", fields)
    }

    func correction(_ fa: XmlNode?) -> InvoiceSection? {
        var fields = Fields()
        for entry in capped(fa.children("DaneFaKorygowanej"), "Korekta") {
            fields.add("Faktura korygowana", joined([issuer(entry.child("NrFaKorygowanej")), date(entry.child("DataWystFaKorygowanej"))], " z "))
            fields.add("Numer KSeF faktury korygowanej", issuer(entry.child("NrKSeFFaKorygowanej"), 50))
            if isOne(entry.child("NrKSeFN")) { fields.add("Numer KSeF faktury korygowanej", [.text("faktura spoza KSeF")]) }
        }
        fields.add("Przyczyna korekty", issuer(fa.child("PrzyczynaKorekty")))
        fields.add("Skutek korekty", label(fa.child("TypKorekty"), correctionEffects))
        fields.add("Okres, którego dotyczy korekta", issuer(fa.child("OkresFaKorygowanej")))
        fields.add("Poprawny numer faktury korygowanej", issuer(fa.child("NrFaKorygowany")))
        fields.add("Kwota przed korektą", amount(fa.child("P_15ZK")))
        fields.add("Kurs waluty przed korektą", number(fa.child("KursWalutyZK"), 0))
        return section("Korekta", fields)
    }

    func advances(_ fa: XmlNode?) -> InvoiceSection? {
        var fields = Fields()
        for entry in capped(fa.children("FakturaZaliczkowa"), "Faktury zaliczkowe") {
            fields.add("Faktura zaliczkowa", issuer(entry.child("NrKSeFFaZaliczkowej"), 50))
            let outside = issuer(entry.child("NrFaZaliczkowej"))
            fields.add("Faktura zaliczkowa", outside.isEmpty ? [] : outside + [.text(" (spoza KSeF)")])
        }
        return section("Faktury zaliczkowe", fields)
    }

    func notes(_ fa: XmlNode?) -> InvoiceSection? {
        let annotations = fa.child("Adnotacje")
        let margin = annotations.child("PMarzy")
        let marginLabel = marginKinds.first { isOne(margin.child($0.0)) }?.1 ?? "procedura marży"
        let flags: [(XmlNode?, String)] = [
            (annotations.child("P_16"), "metoda kasowa"), (annotations.child("P_17"), "samofakturowanie"),
            (annotations.child("P_18"), "odwrotne obciążenie"), (annotations.child("P_18A"), "mechanizm podzielonej płatności"),
            (annotations.child("Zwolnienie").child("P_19"), "zwolnienie z VAT"),
            (annotations.child("NoweSrodkiTransportu").child("P_22"), "wewnątrzwspólnotowa dostawa nowych środków transportu"),
            (annotations.child("NoweSrodkiTransportu").child("P_42_5"), "obowiązek z art. 42 ust. 5 ustawy"),
            (annotations.child("P_23"), "procedura uproszczona trójstronna"), (margin.child("P_PMarzy"), marginLabel),
            (fa.child("FP"), "faktura do paragonu"), (fa.child("TP"), "powiązania między nabywcą a dostawcą"),
        ]
        var fields = Fields()
        for (node, text) in flags where isOne(node) { fields.add("", [.text(text)]) }
        return section("Adnotacje", fields)
    }

    func paymentForm(_ node: XmlNode) -> [[Part]] {
        let description = issuer(node.child("OpisPlatnosci"))
        return [label(node.child("FormaPlatnosci"), paymentForms), description.isEmpty ? [] : [.text("inna: ")] + description]
    }

    func payment(_ fa: XmlNode?) -> InvoiceSection? {
        guard let payment = fa.child("Platnosc") else { return nil }
        var fields = Fields()
        for form in paymentForm(payment) { fields.add("Forma płatności", form) }
        for term in capped(payment.children("TerminPlatnosci"), "Płatność") {
            fields.add("Termin płatności", date(term.child("Termin")))
            let described = term.child("TerminOpis")
            fields.add("Termin płatności", joined([
                issuer(described.child("Ilosc")), issuer(described.child("Jednostka"), 50), issuer(described.child("ZdarzeniePoczatkowe")),
            ], " "))
        }
        if isOne(payment.child("Zaplacono")) { fields.add("Zapłacono", joined([[.text("tak")], date(payment.child("DataZaplaty"))], ", ")) }
        fields.add("Zapłacono", label(payment.child("ZnacznikZaplatyCzesciowej"), ["1": "w części", "2": "w całości, w częściach"]))
        for part in capped(payment.children("ZaplataCzesciowa"), "Płatność") {
            fields.add("Zapłata częściowa", joined(
                [amount(part.child("KwotaZaplatyCzesciowej")), date(part.child("DataZaplatyCzesciowej"))] + paymentForm(part), ", "
            ))
        }
        for (name, title) in [("RachunekBankowy", "Rachunek"), ("RachunekBankowyFaktora", "Rachunek faktora")] {
            for account in capped(payment.children(name), "Płatność") {
                let number = account.child("NrRB")
                let grouped = groupAccount(trimmed(number?.text ?? ""))
                fields.add(title, grouped.map { [.text($0)] } ?? issuer(number, 50), monospaced: true)
                fields.add("SWIFT", issuer(account.child("SWIFT"), 50))
                fields.add("Bank", issuer(account.child("NazwaBanku")))
                fields.add("Opis rachunku", issuer(account.child("OpisRachunku")))
            }
        }
        let discount = payment.child("Skonto")
        fields.add("Skonto", joined([issuer(discount.child("WarunkiSkonta")), issuer(discount.child("WysokoscSkonta"))], "; "))
        fields.add("Link do płatności (nieaktywny)", issuer(payment.child("LinkDoPlatnosci"), 512))
        fields.add("Identyfikator płatności KSeF", issuer(payment.child("IPKSeF"), 50))
        return section("Płatność", fields)
    }

    func terms(_ fa: XmlNode?) -> InvoiceSection? {
        guard let terms = fa.child("WarunkiTransakcji") else { return nil }
        var fields = Fields()
        for contract in capped(terms.children("Umowy"), "Warunki transakcji") {
            fields.add("Umowa", joined([issuer(contract.child("NrUmowy")), date(contract.child("DataUmowy"))], " z "))
        }
        for order in capped(terms.children("Zamowienia"), "Warunki transakcji") {
            fields.add("Zamówienie", joined([issuer(order.child("NrZamowienia")), date(order.child("DataZamowienia"))], " z "))
        }
        let batches = capped(terms.children("NrPartiiTowaru"), "Warunki transakcji").map { issuer($0) }
        fields.add("Numery partii towaru", joined(batches, ", "))
        fields.add("Warunki dostawy", issuer(terms.child("WarunkiDostawy")))
        fields.add("Kurs umowny", joined([number(terms.child("KursUmowny"), 0), issuer(terms.child("WalutaUmowna"), 10)], " "))
        if isOne(terms.child("PodmiotPosredniczacy")) { fields.add("Podmiot pośredniczący", [.text("tak")]) }
        return section("Warunki transakcji", fields)
    }

    func issuerNotes(_ fa: XmlNode?) -> InvoiceSection? {
        let title = "Informacje od wystawcy faktury"
        var fields = Fields()
        for entry in capped(fa.children("DodatkowyOpis"), title) {
            let position = issuer(entry.child("NrWiersza"))
            let key = issuer(entry.child("Klucz")) + (position.isEmpty ? [] : [.text(" (poz. ")] + position + [.text(")")])
            fields.add("Opis dodatkowy", joined([key, issuer(entry.child("Wartosc"))], ": "))
        }
        let exemption = fa.child("Adnotacje").child("Zwolnienie")
        for (name, kind) in [("P_19A", "przepis ustawy"), ("P_19B", "dyrektywa"), ("P_19C", "inna")] {
            fields.add("Podstawa zwolnienia (\(kind))", issuer(exemption.child(name)))
        }
        let settlement = fa.child("Rozliczenie")
        for (name, label) in [("Obciazenia", "Obciążenie"), ("Odliczenia", "Odliczenie")] {
            for entry in capped(settlement.children(name), title) {
                fields.add(label, joined([amount(entry.child("Kwota")), issuer(entry.child("Powod"))], " — "))
            }
        }
        for info in capped(root.child("Stopka").children("Informacje"), title) {
            guard let footer = info.child("StopkaFaktury") else { continue }
            let paragraphs = displayParagraphs(footer.text, limit: 3500, maxParagraphs: entryCap)
            if paragraphs.cut || footer.textTruncated { cut = true }
            for paragraph in paragraphs.paragraphs { fields.add("Stopka", [.issuer(paragraph)]) }
        }
        return section(title, fields, .issuer)
    }

    func registers() -> InvoiceSection? {
        var fields = Fields()
        for entry in capped(root.child("Stopka").children("Rejestry"), "Rejestry") {
            fields.add("Pełna nazwa", issuer(entry.child("PelnaNazwa")))
            fields.add("KRS", issuer(entry.child("KRS"), 50))
            fields.add("REGON", issuer(entry.child("REGON"), 50))
            fields.add("BDO", issuer(entry.child("BDO"), 50))
        }
        return section("Rejestry", fields)
    }

    func technical(versionCode: String?) -> InvoiceSection? {
        let header = root.child("Naglowek")
        var fields = Fields()
        fields.add("Schemat", versionCode.map { $0.isEmpty ? [.text("nieznany")] : [.issuer($0)] } ?? [.text("FA (3)")])
        fields.add("Wytworzono", dateTime(header.child("DataWytworzeniaFa")))
        fields.add("Program wystawcy", issuer(header.child("SystemInfo")))
        return section("Dane techniczne", fields)
    }

    // MARK: Document

    func build() -> InvoiceDocument {
        let fa = root.child("Fa")
        let rawCurrency = trimmed(fa.child("KodWaluty")?.text ?? "")
        let isCode = isUppercase(rawCurrency, count: 3)
        currency = isCode ? rawCurrency : displayText(rawCurrency, limit: 10)
        currencyPart = currency.isEmpty ? [] : [isCode ? .text(currency) : .issuer(currency)]
        let kind = trimmed(fa.child("RodzajFaktury")?.text ?? "")
        let shownKind = displayText(kind, limit: 50)
        let kindTitle = rodzajTitles[kind] ?? (shownKind.isEmpty ? "Faktura" : "Faktura (rodzaj: " + isolated(shownKind) + ")")
        let invoiceNumber = composed(issuer(fa.child("P_2")))
        let title = invoiceNumber.isEmpty ? kindTitle : kindTitle + " nr " + isolated(invoiceNumber)

        var ksef = Fields()
        ksef.add("Numer KSeF", issuer(facts.ksefNumber, 50))
        ksef.add("Przyjęta w KSeF", warsawDateTime(facts.permanentStorageDate).map { [.text($0)] } ?? issuer(facts.permanentStorageDate, 40))
        ksef.add("Zgodność", [.text("plik zgodny ze skrótem zapisanym przy pobraniu (SHA-256)")])
        ksef.add("Link weryfikacyjny", facts.viewUrl.map { [.text($0.absoluteString)] } ?? [])
        var head = [section("Dane z KSeF", ksef, .ksef), dates(fa, kind: kind), party(root.child("Podmiot1"), .seller), party(root.child("Podmiot2"), .buyer)]
        head += capped(root.children("Podmiot3"), "Podmiot trzeci").map { party($0, .third) }
        head += [correction(fa), advances(fa)]

        let faLines = fa.children("FaWiersz")
        let grossBased = !faLines.contains { $0.child("P_11") != nil } && faLines.contains { $0.child("P_11A") != nil }
        let lines = faLines.enumerated().map { line($1, id: $0, .lines(gross: grossBased)) }
        let orders = fa.child("Zamowienie").children("ZamowienieWiersz").enumerated().map { line($1, id: $0, .orders) }

        let vatRows = vatRowKinds.compactMap { kind -> InvoiceVatRow? in
            guard let net = fa.child("P_13_" + kind.suffix) else { return nil }
            let vatPln = kind.hasPln ? fa.child("P_14_" + kind.suffix + "W").map { composed(number($0, 2)) } : nil
            return InvoiceVatRow(
                label: kind.label, net: composed(number(net, 2)),
                vat: kind.hasVat ? composed(number(fa.child("P_14_" + kind.suffix), 2)) : "", vatPln: vatPln
            )
        }

        var total = Fields()
        total.add(totalLabels[kind] ?? "Należność ogółem", amount(fa.child("P_15")))
        total.add("Kurs waluty", number(fa.child("KursWalutyZ"), 0))
        let settlement = fa.child("Rozliczenie")
        total.add("Suma obciążeń", amount(settlement.child("SumaObciazen")))
        total.add("Suma odliczeń", amount(settlement.child("SumaOdliczen")))
        total.add("Do zapłaty", amount(settlement.child("DoZaplaty")))
        total.add("Do rozliczenia", amount(settlement.child("DoRozliczenia")))
        total.add("Wartość zamówienia", amount(fa.child("Zamowienie").child("WartoscZamowienia")))

        var versionCode: String?
        if case .otherVersion(let code) = schema {
            let plain = code?.trimmingCharacters(in: .whitespacesAndNewlines)
            versionCode = plain?.wholeMatch(of: schemaCodePattern) == nil ? "" : plain
        }
        if case .unsupported = schema { versionCode = "" }
        let tail = [notes(fa), payment(fa), terms(fa), issuerNotes(fa), registers(), technical(versionCode: versionCode)]

        var names = NotShownNames()
        var hasAttachment = false
        scan(root, "Faktura", names: &names, hasAttachment: &hasAttachment)
        var notices: [SummaryNotice] = []
        if let versionCode {
            let shown = versionCode.isEmpty ? "nieznana" : isolated(versionCode)
            notices.append(SummaryNotice(text: "Inna wersja schematu faktury (\(shown)) — podgląd może być niepełny.", tone: .warning))
        }
        if hasAttachment {
            notices.append(SummaryNotice(text: "Faktura ma załącznik, którego podgląd nie pokazuje — zobacz go w KSeF.", tone: .warning))
        }
        if !names.list.isEmpty {
            let list = names.list.prefix(NotShownNames.listed).joined(separator: ", ") + (names.isFull ? " i inne" : "")
            notices.append(SummaryNotice(text: "Część danych faktury nie jest pokazana (\(list)) — pełną treść zobaczysz w KSeF.", tone: .warning))
        }
        if invalid {
            notices.append(SummaryNotice(
                text: "Niektóre kwoty lub daty mają nieprawidłowy zapis — pokazano je bez formatowania.", tone: .warning
            ))
        }
        if cut { notices.append(SummaryNotice(text: "Niektóre pola były za długie i zostały skrócone.", tone: .secondary)) }
        for title in cappedSections {
            notices.append(SummaryNotice(text: "Pokazano pierwsze \(entryCap) wpisów w części \(title).", tone: .secondary))
        }

        return InvoiceDocument(
            title: title, notices: notices, head: head.compactMap { $0 }, grossBased: grossBased, lines: lines, orderLines: orders,
            vatCurrency: currency, vatTitle: isCode ? "Podsumowanie VAT (\(currency))" : "Podsumowanie VAT", vatRows: vatRows,
            showsPlnVat: vatRows.contains { $0.vatPln != nil }, total: total.items,
            tail: tail.compactMap { $0 }, viewUrl: facts.viewUrl, fileURL: facts.fileURL, ksefNumber: facts.ksefNumber,
            issueDate: facts.issueDate, invoiceNumber: displayText(facts.invoiceNumber, limit: 256)
        )
    }
}

func buildInvoiceDocument(_ root: XmlNode, schema: InvoiceSchema, facts: InvoiceFacts) -> InvoiceDocument {
    Reader(root: root, schema: schema, facts: facts).build()
}
