# KSeF invoice viewer, PDF export and index recovery (PR C1 and C2, F3) — design

Date: 2026-12-17
Status: final spec for the orchestrator. It is based on the approved draft `pr-c-invoice-viewer-design-draft.md`. The orchestrator's decisions of 2026-12-17 take precedence over the draft, and the schema reconciliation in appendix A replaces every † in the draft. Section 15 lists what changed from the draft and why. Plans: `2026-12-17-ksef-invoice-viewer.md` (C1) and `2026-12-17-ksef-invoice-pdf.md` (C2). ADRs: `0020-invoice-viewer.md` and `0021-checkpoint-index-entries.md` (both proposed).

## 1. Intent

The owner is a Polish sole proprietor (ryczałt, VAT payer). They want to open a fetched invoice and read it like a normal invoice, without going to the KSeF website. They should be able to open it from:
- the menu;
- the widget;
- a notification;
- the **Podsumowanie** window.

They also want to save or print it as a PDF.

**Trust.**
- Everything in the XML is written by the issuer except two things that come from KSeF: the KSeF number and the hash.
- Anyone can invoice this NIP.
- The viewer must never fail silently.

**Two pull requests,** each installable on its own:
- **C1:** recovery of a shrunk `index.jsonl` (P16 part 1), locating and verifying the file (P16 parts 2–3), the safe XML reader, the display model, the **Podgląd faktury** window, and its entry points from the menu, the summary window and the widget.
- **C2:** PDF export, printing, and opening invoices from a notification click (stepping through them with `‹ ›`).

## 2. Goals

1. **One viewer.** **Podgląd faktury** shows a stored purchase or sales invoice from its local XML, in Polish and in the order of a Polish invoice:
   - parties;
   - lines;
   - VAT summary;
   - total;
   - annotations;
   - payment;
   - transaction terms;
   - the issuer's notes.
2. **Entry points.**
   - C1: menu rows (⌥ keeps the KSeF page), widget rows, and the summary window's invoice rows.
   - C2: a click on a new-invoice notification.
3. **PDF (C2).** **Zapisz PDF…** writes an A4, paginated PDF of the same content. **Drukuj…** prints exactly that PDF.
4. **Nothing silent.** Every failure is a visible Polish state with a way out: **Otwórz w KSeF**, **Pokaż w Finderze** or **Otwórz folder faktur**. Data the viewer does not show is named in a notice.
5. **Logic in Core.**
   - In `KsefCore`, tested headlessly: parsing, the display model, path rules, and (C2) the block order and pagination.
   - In `KsefAppTests`: rendering, by renders, and the PDF, by PDFKit assertions.
6. **A shrunk index is recovered loudly** (7.9). At most one notification per run, and re-downloaded invoices are never listed as new.

## 3. Non-goals

- **No change to an invoice.** No editing, sending, issuing, correcting, accepting or rejecting.
- **No official claim.** The output is a readable rendering of the XML, labelled as such on screen and on every PDF page.
- **No QR code** (assumption 4 in section 12). The KSeF number and the verification link (`invoiceViewUrl`, reused) are plain text.
- **No validation.** No arithmetic checks of the invoice, no check of the bank account against the VAT white list, and no network access.
- **No PDF/A, tagged PDF or digital signature.**
- **No rendering of:**
  - FA(3) attachments (`Zalacznik`);
  - PEF/UBL;
  - FA_RR;
  - any root other than `Faktura`.

  Each gets a visible state with both fallbacks.
- **Only FA(3) is verified.** Any other `Faktura` version is rendered best-effort with a notice, and there is no FA(2) schema work.
- **Fixed formats.** No change to:
  - `index.jsonl`, `sales-index.jsonl`, `invoices/`, `sales/`;
  - the existing report and notification variants;
  - the snapshot.

  The one persisted change is two optional keys in `state.json` (7.9).
- **No PDF unless asked.** None is written into the invoice folder, and there is no cache.

## 4. Anti-goals

- **Silent under-reporting.** Every unrecognised element, cut field, capped list or unreadable number produces a notice.
- **Spoofing.** Issuer text must not be able to pose as an app label, the total, a link or another field.
- **Parser exposure.** No XXE, no entity expansion, no external DTDs, and no unbounded memory or time on a hostile file.
- **Clickable paths from the XML** to a web page, the file system or a script.
- **Breaking the fetch.** Only 7.9 touches the run. It never makes a run fail that would otherwise succeed.

## 5. Constraints and recon facts

### 5.1 The app today (re-checked in the worktree, branch `ksef-months-and-taxes`)

- **Purchases on disk.**
  - Each invoice is saved at `invoices/<YYYY>/<MM>/<ksefNumber>.xml` (`Store.saveInvoice`; the private `monthFile` splits `issueDate` on `-`).
  - Before saving, `Sync.swift` checks the number and the date against `ksefNumberPattern` and `issueDatePattern`, and the SHA-256 (Base64) against `invoiceHash` (`verifyInvoiceHash(_:ksefNumber:expected:)`, which throws).
  - `IndexEntry` carries `ksefNumber`, `invoiceNumber`, `issueDate`, `sellerNip`, `sellerName?`, `grossAmount`, `currency`, `permanentStorageDate`, `invoiceHash`, `file` and `savedAt`.
  - `readJsonLines` dedupes by key and drops a torn last line. `Store.entries` holds the distinct entries, and `indexLineCount` counts the raw lines.
- **Sales.**
  - Saved at `sales/<YYYY>/<MM>/<ksefNumber>.xml`, with `sales-index.jsonl` (`SalesIndexEntry`: `buyerType`, `buyerId?`, `buyerName?`, no seller NIP), at most 30 per rolling hour (`salesDownloadCeiling`).
  - Candidates are ledger `Subject1` lines missing from the sales index.
  - A shrunk sales index therefore repairs itself (the missing sales are downloaded again) and is never announced.
- **`state.json`.**
  - `Store` decodes `private struct State: Decodable { let checkpoint: String }`. Unknown keys are ignored.
  - `writeCheckpoint` writes exactly `{"checkpoint":"<v>"}\n`. The golden in `formats.json` is `{"checkpoint":"2026-11-26T07:00:00.1234567+00:00"}\n`, pinned by `StoreTests.testWritesTheTypeScriptBytes`. `RunTests` compares the state with `["checkpoint": HWM]` in three places.
- **Announcements (ADR-0014, `Announce.swift`, `Run.swift`).**
  - The mark counts raw lines of `index.jsonl`.
  - `unannouncedEntries` returns nil (a baseline, logged as `announce mark reset to <n>`) when:
    - the mark is missing;
    - the mark belongs to another folder;
    - `mark.indexLines > lineCount`.

    On a baseline, `run()` saves the mark at the current count before the download.
  - Otherwise, entries at raw positions ≥ mark are added to `saved`.
  - `run()` posts **at most one** notification: `notifies = !quietQuit && (status != .complete || !saved.isEmpty)`. A report section is written when `notifies || !reportNotes.isEmpty`.
  - After the report or the notification succeeds, the mark moves to the store's line count.
  - `formatNotification` has three variants:
    - partial: `KSeF: pobrano częściowo (<n>)` / `<reason> Reszta przy następnym uruchomieniu.`;
    - failed: `KSeF: błąd pobierania faktur`, clipped to 240 characters;
    - complete: `KSeF: <n nowe faktury>`, listing three items plus `i <n> więcej`.
  - The downloads are capped at 60 per rolling hour, with 4 s between downloads.
- **Links.**
  - `AppDelegate.openLink` opens only `KsefLink.isAllowed` URLs (https to `qr.ksef.mf.gov.pl`, `qr-test…` or `qr-demo…`) and logs only the host.
  - `application(_:open:)` receives the widget's https view URL; `Info.plist` has no custom scheme.
  - `invoiceViewUrl(env, sellerNip:, issueDate:, invoiceHash:)` builds the view URL. It carries the seller NIP, the date and the hash, but not the KSeF number.
- **Menu.**
  - `MenuModel.Row { title, url }` is built from `Snapshot.Invoice`, whose `ksefNumber` is **non-optional**. So every menu row has a number, and the draft's "row without a number" branch cannot happen.
  - `MenuItemBuilder` builds the items with `representedObject = row.url`, and a row is enabled only when it has a URL. `MenuItemsTests` pins the label lists and the enabled lists on a never-shown `NSMenu`.
- **Summary window.**
  - `InvoiceRow { id (KSeF number), text, amount, url?, excludable, excluded }`.
  - `SummaryBody(…, open: (URL) -> Void)` passes `open` down to a private `InvoiceLine`, which shows a link-styled `Button` only when `KsefLink.allowedURL(row.url)` is set.
  - The side follows from the list (suppliers → purchases, clients → sales).
- **Notifications.**
  - `Notifier.post(title, body)` sends no `userInfo`.
  - Its delegate is set lazily in `center()` and implements only `willPresent`.
  - `AppModel` wires `notify: { try await Notifier.post($0, $1) }`.
- **Display text.**
  - `displayText(_:limit:)` (`Shared/DisplayText.swift`, compiled into Core) works as follows:
    - control, line-separator and paragraph-separator characters become spaces;
    - bidi controls are removed;
    - the result is trimmed and cut to `limit` characters with `…`.
  - `sellerDisplayName` falls back to `NIP <nip>` or `Sprzedawca bez nazwy`.
  - `menuInvoiceTitle` wraps issuer text in U+2068 … U+2069 by hand; there is no helper yet.
- **Formatting.**
  - `formatAmount(Double, currency)`: pl_PL, 2 decimals, half away from zero, U+00A0 grouping from 10 000, a normal space before the currency.
  - `warsawDay` → `YYYY-MM-DD`; `warsawTime` → `HH:mm:ss`; `reverseDate(_, separator:)`.
  - `KsefTime.millis(iso)` parses the timestamps.
- **Renders.** The repo's tests say that `ImageRenderer` draws a `Form` blank and draws `Link` as a placeholder. Render tests use an `NSHostingView` in a never-shown window and `cacheDisplay`, and write PNGs under `TEST_RUNNER_SETTINGS_RENDER_DIR`.
- **Build.**
  - `widget/project.yml`: the `KsefCoreTests` sources are `CoreTests` with `excludes: ["Fixtures/**"]`, so a new fixture folder needs its own exclude.
  - `scripts/build-app.sh` has no source-check step. The "no WebKit/XSLT/HTML" check is therefore a `KsefCoreTests` test, which CI already runs.
- **Imports.** `KsefCore` may import only Foundation, Security, CryptoKit and CommonCrypto. SwiftUI, AppKit, CoreGraphics, CoreText and PDFKit code lives in `App/`.

### 5.2 FA(3) facts

Verified against a local copy of the FA(3) XSD (not in the repo). Appendix A has the full table, every enumeration and every cap.

- **Root.** `Faktura` in the namespace `http://crd.gov.pl/wzor/2025/06/25/13775/`, with `Naglowek/KodFormularza@kodSystemowy="FA (3)"` and `@wersjaSchemy="1-0E"`.
- **Positive control.** The five E2E templates (accepted by KSeF TEST) validate with xmllint against the local copy.

### 5.3 The review's items for F3 (quoted in the draft, unchanged)

- Round 1: an `XMLParser` in `KsefCore` that builds a bounded, typed model, with no WebKit, XSLT or HTML, and the PDF drawn from the model.
- P16.
- The viewer checklist.
- Notification-click handling.
- A new ADR.
- Forks K1–K5 and K7.

### 5.4 macOS API facts relied on, and what is UNCONFIRMED

- **`XMLParser`** has `shouldResolveExternalEntities`, `externalEntityResolvingPolicy`, `allowedExternalEntityURLs`, DTD delegate callbacks, `lineNumber` and `columnNumber`. Their defaults on macOS 14 are UNCONFIRMED, so all three are set explicitly, and no DTD ever reaches the parser (7.3).
- **`ImageRenderer.render(rasterizationScale:renderer:)`** can draw into a PDF `CGContext`. UNCONFIRMED:
  - that PDFKit can extract the text;
  - which document-info keys Quartz adds.

  C2 Task 1 is a spike that settles both before anything depends on them.
- **`PDFDocument.printOperation(for:scalingMode:autoRotate:)`** prints a PDF through the standard panel.
- **UNCONFIRMED and left to the owner (section 11):**
  - whether Preview turns URL-like text into clickable links;
  - whether a notification click on a quit accessory app launches it and delivers `didReceive`.

## 6. Approaches considered

| | (a) Core model + native SwiftUI + PDF from the model | (b) XSLT → HTML in `WKWebView` | (c) PDF only, drawn with CoreGraphics/CoreText |
|---|---|---|---|
| Hostile XML | One hardened `XMLParser` pass after a byte pre-check; bounded tree; every value through `displayText` and `Text(verbatim:)` | An HTML engine and libxslt on attacker data; remote stylesheet parts to vendor | Same parser as (a) |
| Testability | Core unit tests; renders; PDFKit assertions | Slow, flaky WebKit snapshots | Drawing cannot live in Core |
| Verdict | **Chosen** | Rejected by the review's consensus | Rejected: more code and a second renderer |

**Mechanisms in (a).**
- **PDF.** `ImageRenderer` draws each page into one Quartz PDF context. Pagination is a pure Core function (C2).
- **Fallback, if the spike shows the text cannot be extracted:** one `NSHostingView` per page, `dataWithPDF(inside:)`, and the pages joined with PDFKit (ADR-0020).
- **Print.** Printing reuses the same PDF bytes.

## 7. Decisions

### PR C1 — the viewer

#### 7.1 Locating and verifying an invoice (P16 parts 2 and 3)

```swift
public enum InvoiceSide: String, Sendable { case purchase, sale }
public struct InvoiceRef: Hashable, Sendable {
    public let side: InvoiceSide
    public let ksefNumber: String
    public let knownViewUrl: URL?   // the caller's allow-listed KSeF link, used only when the index has none
    public init(side: InvoiceSide, ksefNumber: String, knownViewUrl: URL?)
}
public func openInvoice(_ ref: InvoiceRef, settings: Settings) -> InvoiceOpenResult
```

`openInvoice` only reads. It runs off the main thread and takes these steps in order. Every message below is pinned character for character.

1. **Folder identity.** `checkDataFolder(dataDir, settings:)`. If it throws, the failure shows its message.
2. **Number.**
   - `ref.ksefNumber` must whole-match `ksefNumberPattern`. Otherwise → `Nieprawidłowy numer KSeF — nie można otworzyć faktury.`
   - The menu takes its numbers from the snapshot, which any process of the same user can write, so the check is not optional.
3. **Index.**
   - The entry is looked up with `readIndex(dataDir:truncate: false)` for a purchase, or `readJsonLines(… sales-index.jsonl …, truncate: false)` for a sale. A loader error shows its message.
   - Purchase not found → `Tej faktury nie ma w pliku index.jsonl.`
   - Sale not found → `Ta faktura sprzedaży nie została jeszcze pobrana — aplikacja pobiera je stopniowo, do 30 na godzinę.` (tone `.warning`). Sale refs only come from ledger rows, so "not in the sales index" always means "not downloaded yet". The draft's ledger lookup is cut.
4. **Path.**
   - The entry's `issueDate` must whole-match `issueDatePattern`, with a month of `01`–`12`. Otherwise → `Nieprawidłowa data faktury w indeksie — nie można otworzyć faktury.`
   - The path is `dataDir/<invoices|sales>/<YYYY>/<MM>/<ksefNumber>.xml`, built only from these two validated values. The entry's `file` field is never read.
5. **File.**
   - `open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)`, then `fstat` on that descriptor must show a regular file. This leaves no check-then-open race.
   - `ENOENT` → `Nie znaleziono pliku faktury. Mógł zostać przeniesiony lub usunięty.`
   - `ELOOP` or not a regular file → `Plik faktury nie jest zwykłym plikiem — podgląd wyłączony.`
   - Any other errno → `Nie można otworzyć pliku faktury.`
   - At most 5 MiB + 1 byte (5 242 881) is read from that descriptor. A size above 5 MiB (5 242 880 bytes), by `st_size` or by the bytes read, → `Plik faktury jest za duży do podglądu (<x,y> MB, limit 5 MB).`
     - `<x,y>` is max(`st_size`, bytes read) / 1 048 576, with one decimal and a comma; a 10 485 760-byte file shows `10,0`.
6. **Hash.** `verifyInvoiceHash(bytes, ksefNumber:, expected: entry.invoiceHash)`. If it throws → `Plik faktury ma inny skrót SHA-256 niż zapisany przy pobraniu — podgląd wyłączony.` Nothing is parsed.
7. **Read** the XML (7.3), then **build** the model (7.4–7.6). This step is one public function, also used by the app's render tests:
   ```swift
   public struct InvoiceReadFailure: Error, Equatable { public let kind: InvoiceFailureKind; public let text: String }
   public func invoiceDocument(xml: Data, facts: InvoiceFacts) -> Result<InvoiceDocument, InvoiceReadFailure>
   ```
   `InvoiceFacts` carries the entry's `ksefNumber`, `issueDate`, `invoiceNumber` and `permanentStorageDate`, the checked `viewUrl` and the `fileURL`. `openInvoice` adds `viewUrl`, `fileURL` and `folderURL` to its failure.

**What every failure carries:**

```swift
public enum InvoiceFailureKind: String, Sendable {
    case folder, number, notInIndex, salePending, date, missing, notRegular, unreadable, tooLarge, hash,
         encoding, doctype, complexity, malformed, unsupported
}
public struct InvoiceFailure: Equatable, Sendable {
    public let kind: InvoiceFailureKind; public let text: String; public let tone: SummaryTone
    public let viewUrl: URL?; public let fileURL: URL?; public let folderURL: URL
}
public enum InvoiceOpenResult: Equatable, Sendable { case document(InvoiceDocument), failure(InvoiceFailure) }
```

- `viewUrl` is `invoiceViewUrl` over the entry, kept only if it passes `KsefLink.isAllowed`. For a purchase the seller NIP is `sellerNip`; for a sale it is the settings' NIP. Without an entry, `viewUrl` is `ref.knownViewUrl`, re-checked with `KsefLink.isAllowed`.
- `fileURL` is set once step 5 opened a regular file.
- `folderURL` is always set: the invoice folder.
- `tone` is `.error`, except `.warning` for `salePending`.
- The shell logs `viewer: <kind>`, with no number, NIP or path (K4).

**Widget link back to an invoice:**

```swift
public func invoiceRef(forViewUrl url: URL, settings: Settings) -> InvoiceRef?
```

- It requires `KsefLink.isAllowed(url)`.
- It then reads the purchase index (`truncate: false`) and, for each entry, recomputes `invoiceViewUrl(settings.environment, sellerNip: entry.sellerNip, issueDate: entry.issueDate, invoiceHash: entry.invoiceHash)`.
- The strings must be exactly equal. The URL is never parsed for values.
- The first match → `InvoiceRef(side: .purchase, ksefNumber: entry.ksefNumber, knownViewUrl: url)`. No match → nil.

#### 7.2 Entry points (C1)

**Menu rows.**
- `MenuModel.Row` becomes `Row { title, url, ksefNumber: String }`. The number is non-optional, because the snapshot's is.
- `MenuItemBuilder` gains `openInvoice: (InvoiceRef) -> Void`.
- Each invoice row becomes two items:
  1. **Primary item.**
     - Title unchanged.
     - Action `openInvoiceClicked(_:)`.
     - `representedObject` is the KSeF number as an `NSString`.
     - Always enabled: the viewer handles every failure.
     - The click calls `openInvoice(InvoiceRef(.purchase, number, knownViewUrl: row.url))`.
  2. **Alternate item**, only when `row.url != nil`.
     - Title `<title> — w KSeF`.
     - `isAlternate = true`, `keyEquivalentModifierMask = [.option]`.
     - Action `openRowClicked(_:)`, with `representedObject = row.url`, as today.

**Widget rows.**
- `application(_:open:)` checks each URL with `KsefLink.isAllowed`. For an allowed URL it calls `invoiceRef(forViewUrl:settings:)` off the main thread.
  - A match opens the viewer.
  - No match, or no ready settings, opens the browser as today, with the log line `widget link not in the index`.
- The widget, its snapshot and its entitlements do not change.

**Summary rows.**
- `SummaryBody` and `SummaryView` gain `openInvoice: (InvoiceRef) -> Void`. `PartyList` gains `side: InvoiceSide`: `.purchase` for `Najwięksi dostawcy`, `.sale` for `Najwięksi klienci`.
- `InvoiceLine` always shows the row text as a link-styled `Button`, which calls `openInvoice(InvoiceRef(side, row.id, knownViewUrl: KsefLink.allowedURL(row.url)))`.
- When the URL is allowed, the row also has `.contextMenu { Button("Otwórz w KSeF") { open(url) } }`.

**Notifications** come in C2 (7.11). In C1 a notification click still only activates the app.

#### 7.3 Reading the XML safely

**Pre-checks on the bytes, in this order, before any parser sees them** (`checkInvoiceBytes`):
1. A UTF-8 BOM is allowed and skipped.
2. A UTF-16 or UTF-32 BOM, or bytes that are not valid UTF-8 (`String(validating:as: UTF8.self)` is nil), → `Plik faktury nie jest zapisany w UTF-8 — podgląd wyłączony.`
3. An XML declaration whose `encoding` is not `UTF-8` (case-insensitive) → the same message.
4. The byte sequences `<!DOCTYPE` or `<!ENTITY` anywhere (case-sensitive, as in XML) → `Plik faktury zawiera deklarację DOCTYPE — podgląd wyłączony ze względów bezpieczeństwa.`

Checking UTF-8 first is what makes the byte scan sound. A `<!DOCTYPE` inside a comment or CDATA is also refused; that is accepted.

**Parser** (defence in depth, `parseInvoiceXml`):
- `XMLParser(data:)` with these set explicitly:
  - `shouldResolveExternalEntities = false`;
  - `externalEntityResolvingPolicy = .never`;
  - `allowedExternalEntityURLs = []`;
  - `shouldProcessNamespaces = true`;
  - `shouldReportNamespacePrefixes = false`.
- The delegate calls `abortParsing()` on any DTD callback: `foundElementDeclarationWithName`, `foundAttributeDeclarationWithName`, `foundInternalEntityDeclarationWithName`, `foundExternalEntityDeclarationWithName`, `foundUnparsedEntityDeclarationWithName`, `foundNotationDeclarationWithName` and `resolveExternalEntityName`. The result is the DOCTYPE failure.
- Processing instructions and comments are ignored. CDATA is decoded as UTF-8 text.

**Bounded tree.**
- The tree is `XmlNode { namespace, name, attributes, text, textTruncated, children }`. Only `KodFormularza` keeps its attributes.
- The delegate aborts with `Plik faktury ma zbyt złożoną budowę do podglądu.` (kind `complexity`) on any of:
  - depth > 32;
  - more than 200 000 elements;
  - more than 10 000 children named `FaWiersz`, or 10 000 named `ZamowienieWiersz` (the schema maximum for each).
- **Why 200 000 elements, not the draft's 100 000:** a schema-valid invoice with 10 000 lines of 10–25 children exceeds 100 000. The 5 MiB cap is the real bound.
- A text node keeps at most 20 000 Unicode scalars; the rest is dropped and the node is marked truncated.
- A parse error → `Nie można odczytać pliku XML faktury (wiersz <l>, kolumna <c>).` The parser's English message goes only to the log.

**Version dispatch** keys on the root's local name and `KodFormularza@kodSystemowy`:

| Root | Result |
|---|---|
| `Faktura` in the FA(3) namespace with `kodSystemowy` `FA (3)` | verified; no notice |
| `Faktura` in any other namespace, or with another or a missing `kodSystemowy` | rendered by the same builder (child names matched in the root's namespace), with the notice `Inna wersja schematu faktury (<kod>) — podgląd może być niepełny.` (`.warning`); `<kod>` is `isolated(displayText(kodSystemowy, limit: 40))`, or `nieznana` when missing or empty |
| any other root | failure `unsupported`: `Podgląd nie obsługuje tego rodzaju dokumentu (<nazwa>).`, where `<nazwa>` is `isolated(displayText(localName, limit: 40))` |

The FA(2) namespace is not hard-coded (decision 2).

#### 7.4 What the viewer reads

Appendix A.1 classifies every child of the 45 containers the builder enters as **read**, **silent** or **noticed**. These are all children of `Faktura`, `Fa`, `Podmiot1`, `Podmiot2`, `Podmiot3`, `FaWiersz`, `Platnosc` and `Adnotacje`, and of their read sub-containers. A script, kept outside the repo, checked that the table is complete.

- **Read:** shown as described in 7.5.
- **Silent:** known, not shown, and no notice. Their content is technical, or a negation marker whose value `1` means "not applicable":
  - `WariantFormularza`, `JST`, `GV`, `IDNabywcy`, `UU_ID`, `UU_IDZ`, `GLN`, `RachunekWlasnyBanku`, `ZwrotAkcyzy`;
  - `DaneFaKorygowanej/NrKSeF`, `FakturaZaliczkowa/NrKSeFZN`, `PlatnoscInna`, `RolaInna`;
  - `P_19N`, `P_22N`, `P_PMarzyN`.
- **Noticed:** known, not shown, and named in the notice. They are listed below with their Polish names:

  | Element | Name in the notice |
  |---|---|
  | `PodmiotUpowazniony` | `podmiot upoważniony` |
  | `Podmiot1K` | `sprzedawca przed korektą` |
  | `Podmiot2K` | `nabywca przed korektą` |
  | `ZaliczkaCzesciowa` | `zaliczki częściowe` |
  | `NowySrodekTransportu` | `nowe środki transportu` |
  | `WarunkiTransakcji/Transport` | `transport` |

  `Zalacznik` gets its own notice: `Faktura ma załącznik, którego podgląd nie pokazuje — zobacz go w KSeF.`
- **Unknown:** any other element child of a read container. It is named in the notice through `isolated(displayText(localName, limit: 40))`.
- **The notice.** `Część danych faktury nie jest pokazana (<nazwy>) — pełną treść zobaczysz w KSeF.` (`.warning`).
  - At most 10 names, in document order, each listed once, joined by `, `. Beyond 10 names, ` i inne` is appended.
- The children of silent and noticed elements are not inspected. Text mixed into a container element is ignored.

#### 7.5 Fields shown, in order

Values are display-safe strings, and labels are app constants.

**Isolation rule.**
- **Issuer part:** a string taken from XML text and shown through `displayText`. Dates, amounts and enumeration labels that the app validated and re-formatted are not issuer parts.
- A value made of **exactly one** issuer part is shown as is.
- A value that combines an issuer part with anything else wraps each issuer part in U+2068 … U+2069 with the new `isolated(_:)` helper in `Shared/DisplayText.swift`.
- The test code writes this `iso("…")`.

**Text limits** (`displayText`):
- codes (`Indeks`, `GTIN`, `PKWiU`, `CN`, `PKOB`, `GTU`, `Procedura`, `KodWaluty`, identifiers): 50;
- names, address lines, `P_7`, `LinkDoPlatnosci`: 512;
- every other single value: 256.

**Fallbacks.**
- A field whose value is empty after `displayText` is left out.
- Empty party names fall back to:
  - seller: `sellerDisplayName` → `NIP <nip>` / `Sprzedawca bez nazwy`;
  - buyer: `Nabywca bez nazwy`;
  - `Podmiot3`: `Podmiot bez nazwy`.

**The document** is built from these parts, in this order:

1. **Notices** (above the title), in this order:
   1. version;
   2. `Zalacznik`;
   3. not shown;
   4. invalid values;
   5. cut;
   6. caps, in section order.
2. **Title.** `<rodzaj> nr <iso(P_2)>`. `RodzajFaktury` maps as follows:

   | Code | `<rodzaj>` |
   |---|---|
   | `VAT` | `Faktura` |
   | `KOR` | `Faktura korygująca` |
   | `ZAL` | `Faktura zaliczkowa` |
   | `ROZ` | `Faktura rozliczeniowa` |
   | `UPR` | `Faktura uproszczona` |
   | `KOR_ZAL` | `Faktura korygująca fakturę zaliczkową` |
   | `KOR_ROZ` | `Faktura korygująca fakturę rozliczeniową` |
   | anything else | `Faktura (rodzaj: <iso(kod)>)` |
3. **Sections before the lines** (`head`). Each is an `InvoiceSection { title, fields, style }`. A section with no fields is left out.

   - **`Dane z KSeF`** (style `.ksef`; the only section built from KSeF metadata, not the XML):
     - `Numer KSeF`;
     - `Przyjęta w KSeF` (`warsawDateTime(permanentStorageDate)`);
     - `Zgodność` = `plik zgodny ze skrótem zapisanym przy pobraniu (SHA-256)`;
     - `Link weryfikacyjny` = `viewUrl.absoluteString`, plain text, when set.
   - **`Daty`:**
     - `Data wystawienia` (`P_1`) and `Miejsce wystawienia` (`P_1M`);
     - from `P_6`: `Data dostawy lub wykonania usługi`, or `Data otrzymania zapłaty` for `ZAL` and `KOR_ZAL`;
     - `Okres` = `<od> – <do>` (`OkresFa`, en dash with spaces);
     - `Dokumenty WZ` (the `WZ` values joined by `, `; capped).
   - **`Sprzedawca`**, **`Nabywca`**, and **`Podmiot trzeci`** (one section per `Podmiot3`, capped). Fields in this order:
     - `Nazwa`;
     - the identifier:
       - `NIP` (`PrefiksPodatnika` + NIP, e.g. `PL1234567890`);
       - or `Numer VAT UE` (`<KodUE><iso(NrVatUE)>`);
       - or `Identyfikator podatkowy` (`<KodKraju> <iso(NrID)>`, or the bare `NrID` without a country);
       - or `Identyfikator` = `brak`;
       - or `Identyfikator wewnętrzny` (`IDWew`);
     - `EORI`;
     - `Adres`: one field per line, `AdresL1` with the label and `AdresL2` with an empty label, plus the country code on its own line when it is not `PL`;
     - `Adres korespondencyjny`, laid out the same way;
     - `E-mail` and `Telefon`, for each `DaneKontaktowe`;
     - `Status` (seller only);
     - `Numer klienta`;
     - `Rola` and `Udział` (`<n>%`), for `Podmiot3`.

     Codes that are app-validated (`[A-Z]{2}` country or prefix, a ten-digit NIP) are not issuer parts.
   - **`Korekta`** (any correction field present):
     - for each `DaneFaKorygowanej`: `Faktura korygowana` = `<iso(nr)> z <data>`, and `Numer KSeF faktury korygowanej` = `NrKSeFFaKorygowanej` (display only, never matched against `ksefNumberPattern`) or `faktura spoza KSeF` (`NrKSeFN`);
     - `Przyczyna korekty`;
     - `Skutek korekty` (A.2);
     - `Okres, którego dotyczy korekta`;
     - `Poprawny numer faktury korygowanej`;
     - `Kwota przed korektą` (`P_15ZK`) and `Kurs waluty przed korektą`.
   - **`Faktury zaliczkowe`**: for each `FakturaZaliczkowa`, `Faktura zaliczkowa` = the KSeF number, or `<iso(nr)> (spoza KSeF)`.
4. **`Pozycje`** (`lines`, from `FaWiersz`). Columns: `Lp.`, `Nazwa`, `Ilość`, `J.m.`, `Cena jedn. netto` (or `brutto`), `Rabat`, `Stawka`, `Wartość netto` (or `brutto`).
   - **Gross mode** (`grossBased`): no line has `P_11` and at least one has `P_11A`. Then the price and value come from `P_9B`/`P_11A`; otherwise from `P_9A`/`P_11`. A line missing the field gives an empty cell.
   - **`Rabat`** is the `P_10` amount.
   - **`Stawka`** (A.2):
     - `23`, `22`, `8`, `7`, `5`, `4`, `3` → `<n>%`;
     - `0 KR` → `0%`;
     - `0 WDT` → `0% WDT`;
     - `0 EX` → `0% eksport`;
     - `zw`, `oo`, `np I`, `np II` → as written;
     - `P_12_XII` → `<n>% (OSS)`;
     - anything else → the raw text.
   - **`details`**, a second line under `Nazwa`. These parts, in this order, are joined by ` · `:
     - `Indeks <iso>`, `GTIN <iso>`, `PKWiU <iso>`, `CN <iso>`, `PKOB <iso>`;
     - `<iso(GTU)>`, `<iso(Procedura)>`;
     - `data <DD.MM.YYYY>` (`P_6A`);
     - `zał. 15` (`P_12_Zal_15` = 1);
     - `VAT <kwota>` (`P_11Vat`), `akcyza <kwota>`, `kurs <kurs>`.
   - **`beforeCorrection`** when `StanPrzed` = 1. The row is marked `przed korektą`.
   - **Cap:** 10 000 lines (the parser's cap; no notice is needed below it).
5. **`Pozycje zamówienia`** (`orderLines`, from `Zamowienie/ZamowienieWiersz`). Same columns, net only: `P_9AZ` and `P_11NettoZ`. `P_11VatZ` goes into `details` as `VAT <kwota>`.
6. **`Podsumowanie VAT`** (`vatRows`, in the currency `KodWaluty`).
   - One row for each `P_13_x` present, in schema order, with these labels (A.2):

     | Field | Label |
     |---|---|
     | `_1` | `23% lub 22%` |
     | `_2` | `8% lub 7%` |
     | `_3` | `5%` |
     | `_4` | `ryczałt dla taksówek` |
     | `_5` | `procedura OSS` |
     | `_6_1` | `0% (kraj)` |
     | `_6_2` | `0% (WDT)` |
     | `_6_3` | `0% (eksport)` |
     | `_7` | `zwolnione` |
     | `_8` | `poza krajem` |
     | `_9` | `usługi art. 100 ust. 1 pkt 4` |
     | `_10` | `odwrotne obciążenie` |
     | `_11` | `procedura marży` |

   - `net` comes from `P_13_x`. `vat` comes from `P_14_x`, and is empty for `_5` without `P_14_5` and for `_6_1`…`_11`, which have none.
   - `vatPln` comes from `P_14_xW`, for `_1`–`_4` only. `showsPlnVat` is true when any `W` is present.
7. **Total** (`total`, a list of fields). The first field is `P_15` with a label by kind, from the `P_15` documentation:

   | Kind | Label |
   |---|---|
   | `VAT`, `UPR` | `Należność ogółem` |
   | `KOR` | `Kwota korekty` |
   | `ZAL`, `KOR_ZAL` | `Kwota zapłaty` |
   | `ROZ`, `KOR_ROZ` | `Kwota pozostała do zapłaty` |
   | other | `Należność ogółem` |

   Then, when present:
   - `Kurs waluty` (`KursWalutyZ`);
   - `Suma obciążeń`, `Suma odliczeń`, `Do zapłaty`, `Do rozliczenia` (`Rozliczenie`);
   - `Wartość zamówienia` (`Zamowienie/WartoscZamowienia`).

   All amounts are `<kwota> <KodWaluty>`. The total is built only from typed fields.
8. **Sections after the lines** (`tail`):
   - **`Adnotacje`.** One field per flag set to `1`, with an empty label. Negation markers never become flags. The flags, in this order (A.2):
     - `metoda kasowa`;
     - `samofakturowanie`;
     - `odwrotne obciążenie`;
     - `mechanizm podzielonej płatności`;
     - `zwolnienie z VAT`;
     - `wewnątrzwspólnotowa dostawa nowych środków transportu`;
     - `obowiązek z art. 42 ust. 5 ustawy`;
     - `procedura uproszczona trójstronna`;
     - `procedura marży` or its kind;
     - `faktura do paragonu` (`FP`);
     - `powiązania między nabywcą a dostawcą` (`TP`).
   - **`Płatność`:**
     - `Forma płatności` (A.2, or `inna: <iso(OpisPlatnosci)>`);
     - for each `TerminPlatnosci`, `Termin płatności` = a date, or `<iso(Ilosc)> <iso(Jednostka)> <iso(ZdarzeniePoczatkowe)>`;
     - `Zapłacono`:
       - `Zaplacono` → `tak, <data>`;
       - `ZnacznikZaplatyCzesciowej` 1 → `w części`;
       - `ZnacznikZaplatyCzesciowej` 2 → `w całości, w częściach`;
     - for each `ZaplataCzesciowa`, `Zapłata częściowa` = `<kwota> <waluta>, <data>, <forma>`;
     - for each `RachunekBankowy`: `Rachunek` (monospaced; when it matches `^[0-9A-Z]{10,34}$` it is grouped in fours from the end with spaces), then `SWIFT`, `Bank` and `Opis rachunku`;
     - for each `RachunekBankowyFaktora`: `Rachunek faktora`, laid out the same way;
     - `Skonto` = `<iso(warunki)>; <iso(wysokość)>`;
     - `Link do płatności (nieaktywny)`, plain text;
     - `Identyfikator płatności KSeF`.
   - **`Warunki transakcji`:**
     - for each `Umowy` entry: `Umowa`, either `<iso(nr)> z <data>` or the single part present;
     - for each `Zamowienia` entry: `Zamówienie`, laid out the same way;
     - `Numery partii towaru` (joined by `, `);
     - `Warunki dostawy`;
     - `Kurs umowny` = `<kurs> <iso(waluta)>`;
     - `Podmiot pośredniczący` = `tak`.
   - **`Informacje od wystawcy faktury`** (style `.issuer`, boxed, with the caption `Tekst wpisany przez wystawcę — aplikacja go nie sprawdza.`):
     - for each `DodatkowyOpis`: `Opis dodatkowy` = `<iso(Klucz)> (poz. <iso(NrWiersza)>): <iso(Wartosc)>`, or without the `(poz. …)` part;
     - `Podstawa zwolnienia (przepis ustawy)`, `(dyrektywa)` or `(inna)`, from `P_19A`, `P_19B` or `P_19C`;
     - for each entry under `Rozliczenie`: `Obciążenie` or `Odliczenie` = `<kwota> <waluta> — <iso(Powod)>`;
     - for each paragraph of each `Stopka/Informacje/StopkaFaktury`: `Stopka`.
   - **`Rejestry`:** `Pełna nazwa`, `KRS`, `REGON`, `BDO`, for each entry.
   - **`Dane techniczne`:**
     - `Schemat` = `FA (3)` when verified, otherwise `displayText(kodSystemowy, limit: 40)`, or `nieznana`;
     - `Wytworzono` (`warsawDateTime(DataWytworzeniaFa)`);
     - `Program wystawcy`.

**Caps.** These repeatable elements are capped at 50 entries:
- `Podmiot3`, `DaneFaKorygowanej`, `FakturaZaliczkowa`, `DodatkowyOpis`;
- `TerminPlatnosci`, `ZaplataCzesciowa`, `RachunekBankowy`, `RachunekBankowyFaktora`;
- `Umowy`, `Zamowienia`, `NrPartiiTowaru`, `WZ`;
- `Obciazenia`, `Odliczenia`;
- `Stopka/Informacje`, `Rejestry`.

Over the cap → `Pokazano pierwsze 50 wpisów w części <tytuł sekcji>.` (`.secondary`), once per section.

#### 7.6 Formatting

**Numbers.**
- `formatDecimal(_ text: String, minFractionDigits: Int) -> String?` works on the string, never on `Double`. It requires the whole value to match `-?(0|[1-9][0-9]{0,21})(\.[0-9]{1,8})?`. It then:
  - removes the trailing zeros of the fraction;
  - pads the fraction to `minFractionDigits`;
  - uses a comma as the decimal separator;
  - groups the integer part in threes with U+00A0, only from 5 integer digits up.

  It never rounds. Its sign and grouping equal `formatAmount`'s, which `testFormatDecimalMatchesFormatAmount` pins.
- Reference outputs (from `scripts/expected.py`):

  | Input | Output |
  |---|---|
  | `12345.60` | `12 345,60` (U+00A0) |
  | `1230` | `1230,00` |
  | `0.00000001` | `0,00000001` |
  | `-3` | `-3,00` |
  | `2.5`, min 0 | `2,5` |
  | `1e309`, `NaN`, `12,5`, `01.5`, `.5` | nil |
- Money (`P_11`, `P_11A`, `P_13_*`, `P_14_*`, `P_15`, line VAT, payments) uses min 2, with ` <KodWaluty>` where the field shows a currency.
- Prices (`P_9A`, `P_9B`, `P_9AZ`) use min 2. Quantities, exchange rates and `Udzial` use min 0.
- `KodWaluty` must match `^[A-Z]{3}$`. Otherwise it is shown through `displayText(_, limit: 10)`.

**Dates and times.**
- A plain date must whole-match `issueDatePattern`, with month `01`–`12` and day `01`–`31`. It becomes `DD.MM.YYYY` by reordering the string, with no time zone, because a date is not an instant.
- A date-time is `warsawDateTime(_ iso: String) -> String?`: `KsefTime.millis`, then `reverseDate(warsawDay(d), separator: ".") + " " + warsawTime(d).prefix(5)`. For example, `2026-12-10T08:30:00Z` → `10.12.2026 09:30`.

**Invalid values.** A number or date that fails its rule is shown as `displayText(raw, limit: 40)`, plus one notice: `Niektóre kwoty lub daty mają nieprawidłowy zapis — pokazano je bez formatowania.` (`.warning`).

**Cut values.** A cut value (by `displayText`, a 20 000-scalar text node, or `displayParagraphs`) adds one notice: `Niektóre pola były za długie i zostały skrócone.` (`.secondary`).

**Paragraphs.** `displayParagraphs(_ raw: String, limit: Int, maxParagraphs: Int) -> (paragraphs: [String], cut: Bool)` lives in `Shared/DisplayText.swift`.
- It splits on `\r\n`, `\r` and `\n`, applies `displayText(_, limit:)` to each paragraph, and drops the empty ones.
- `StopkaFaktury` uses limit 3500 (the schema maximum, so a valid footer is never cut) and at most 50 paragraphs.

#### 7.7 Display model (Core)

```swift
public enum InvoiceSectionStyle: Sendable { case plain, ksef, issuer }
public struct InvoiceField: Equatable, Sendable { public let label: String; public let value: String; public let monospaced: Bool }
public struct InvoiceSection: Equatable, Sendable { public let title: String; public let fields: [InvoiceField]; public let style: InvoiceSectionStyle }
public struct InvoiceLine: Equatable, Sendable, Identifiable {
    public let id: Int    // position, 0-based
    public let number, name: String; public let details: String?
    public let quantity, unit, unitPrice, discount, rate, value: String
    public let beforeCorrection: Bool
}
public struct InvoiceVatRow: Equatable, Sendable { public let label, net, vat: String; public let vatPln: String? }
public struct InvoiceDocument: Equatable, Sendable {
    public let title: String
    public let notices: [SummaryNotice]
    public let head: [InvoiceSection]
    public let grossBased: Bool
    public let lines: [InvoiceLine]
    public let orderLines: [InvoiceLine]
    public let vatCurrency: String
    public let vatRows: [InvoiceVatRow]
    public let showsPlnVat: Bool
    public let total: [InvoiceField]
    public let tail: [InvoiceSection]
    public let viewUrl: URL?; public let fileURL: URL
    public let ksefNumber: String; public let issueDate: String; public let invoiceNumber: String   // from the index entry
}
```

- `InvoiceDocument` carries no `blocks` in C1. The screen lays out `head`, the two line tables, the VAT table, the total and `tail` directly.
- C2 adds `InvoiceBlock` and `invoiceBlocks(_:)` (7.10), because only pagination needs a flat list of units. Adding them in C1 would be an abstraction with no user.
- **No `URL` is ever built from XML content.** `viewUrl` comes from the index or the caller and passes `KsefLink.isAllowed`.
- **Files:**
  - `widget/Core/InvoiceLocate.swift`: 7.1;
  - `widget/Core/InvoiceXml.swift`: 7.3;
  - `widget/Core/InvoiceDocument.swift`: 7.4–7.7;
  - `widget/Core/InvoiceFormat.swift`: `formatDecimal`, `plainDate`, `groupAccount`; `warsawDateTime` is in `Report.swift` (7.9 uses it first).

  `isolated` and `displayParagraphs` go in `widget/Shared/DisplayText.swift`.

#### 7.8 The viewer window

- **Presenter.** `WindowPresenter.showInvoice(_ refs: [InvoiceRef], at index: Int)` uses one viewer window, reused; a new request replaces its content. C1 always passes one ref.
- **Window.**
  - The title is the constant `Podgląd faktury`; no issuer text ever appears in a window title.
  - Width 820 pt, resizable; minimum 640 × 480.
  - `Okno › Zamknij okno` (⌘W) closes it.
- **Loading.** `openInvoice` runs in `Task.detached`. Until it returns, the window shows `Wczytywanie faktury…`. A result for an older request is dropped.
- **Toolbar** (SwiftUI buttons in the content, not an `NSToolbar`):
  - **Otwórz w KSeF**, when `viewUrl` is set; it goes through `AppDelegate.openLink`;
  - **Pokaż w Finderze**, when `fileURL` is set (`NSWorkspace.shared.activateFileViewerSelecting`);
  - **Otwórz folder faktur**, on failures only.

  C2 adds **Zapisz PDF…**, **Drukuj…** and `‹ ›`.
- **The note under the toolbar** (pinned, `.secondary`): `Podgląd pliku XML faktury z KSeF przygotowany przez aplikację — to nie jest oficjalna wizualizacja KSeF. Fakturą jest plik XML zapisany w KSeF.`
- **Body.** `ScrollView { LazyVStack(alignment: .leading, spacing: 12) { … } }` in document order. The line tables use `ForEach(lines)` inside the lazy stack, so 10 000 lines do not lay out at once.
  - The views use only `VStack`, `HStack`, `Grid`, `Text(verbatim:)`, `Divider` and `RoundedRectangle` strokes. There is no `Form`, no `Link`, no `containerBackground`, and no `AttributedString` or Markdown.
  - Each label and each value is its own `Text`.
- **Look-alike defence.**
  - Labels are `.secondary` in a fixed left column (160 pt).
  - `Dane z KSeF` has a bold label column.
  - The total and the VAT table come only from typed fields.
  - All issuer free text is inside the one bordered issuer box, under its caption.
- **Failure state.** A full-width message in its tone colour, with the buttons from 7.1. Notices are listed above the title in their tone.
- **Views** live in `App/Views/InvoiceView.swift`:
  - `InvoiceView(state:)` is the window content.
  - `InvoiceBody(document:)` is the document part, rendered by the tests.
  - `InvoiceSectionView`, `InvoiceLinesTable`, `InvoiceVatTable`, `InvoiceTotalView` and `IssuerBox` are internal subviews, reused by C2.

#### 7.9 The checkpoint records the index's entry count, and a shrunk index is recovered as one summary line (P16 part 1, ADR-0021)

**What the analysis of `Announce.swift` shows** (decision 7). Today, without this rule:
- An `index.jsonl` restored from an older copy, or emptied, keeps `state.json`'s checkpoint. The lost invoices are never downloaded again: a silent gap.
- With only a rewind, as the draft had it:
  - each later run re-downloads up to 60 invoices;
  - `run()` sends one notification per run, but `KSeF: pobrano częściowo (60)` and finally `KSeF: <n> nowe faktury` list **old** invoices as new;
  - that repeats hourly for ⌈lost / 60⌉ runs.
- The mark itself never causes a false announcement. A shrink only lowers positions, so an entry at or above the mark after the shrink was already unannounced before it.

  Entries that were saved but not yet announced when the shrink happened can drop below the mark. They are then never announced individually (case F below).

**Rule.**
1. **Field.** `writeCheckpoint` writes `{"checkpoint":"<v>","indexEntries":<n>}` plus `\n`, where `<n>` is `entries.count`: the distinct entries after dedupe and torn-line truncation. Duplicates, or a torn tail, therefore never look like a shrink.
2. **Check** (`Store.rewindIfIndexShrank(start:)`). It is called by `run()` after `Store.open` and the read of the entries beyond the announce mark, and only when not a dry run. When `state.json` has `indexEntries` and `entries.count < indexEntries`:
   - `resumeFrom` = the earliest of the stored checkpoint and the newest surviving `permanentStorageDate` (by `KsefTime.millis`). With no survivors, it is `start` (`"<startDate>T00:00:00Z"`).
   - `recoverUntil` = the later of the stored checkpoint and any `recoverUntil` already stored.
   - Both are **persisted immediately**, as `{"checkpoint":resumeFrom,"indexEntries":found,"recoverUntil":…}`, so a run that fails afterwards loses nothing.
   - It returns `IndexShrink { expected, found, resumeFrom }`, and the log says `index has <found> entries, state expects <expected>: checkpoint rewound`.
3. **`recoverUntil`** is written back by every `writeCheckpoint` while the checkpoint is earlier than it, and dropped once the checkpoint reaches it.
4. **Recovered vs new.** In `run()`, a saved invoice whose `permanentStorageDate` ≤ `recoverUntil` is **recovered**: it had been saved before. The rest of `saved`, including earlier unannounced entries, is new. `RunSummary.saved` holds only the new ones, so the existing report list and notification variants never show a recovered invoice.
5. **One notification per run.** A run with a shrink detected in that run, or with recovered invoices > 0, and status not `.failed`, sends the **recovery notification** instead of the partial or complete one:
   - title: `KSeF: uzupełnianie pliku index.jsonl`;
   - body: these parts joined by a space, clipped to 240 characters like the failure body:
     1. `W pliku index.jsonl brakowało faktur: <expected − found> z <expected>.` — only in the run that detected the shrink;
     2. `Ponownie pobrane: <k>.`;
     3. `Nowe faktury: <j>.` — only when j > 0;
     4. `<reason> Reszta przy następnym uruchomieniu.` — only when partial;
     5. `Szczegóły w raporcie.`

   A `.failed` run sends the existing failure notification, unchanged; the facts go to the report notes. The repeated-failure rule is unchanged.
6. **Report notes** (`reportNotes`, so a report section is written even without a notification):
   - detection: `Plik index.jsonl ma mniej faktur (<found>) niż przy ostatnim zapisie stanu (<expected>) — pobieranie wznowiono od <warsawDateTime(resumeFrom)>.`
   - recovered > 0: `Ponownie pobrane faktury, których brakowało w pliku index.jsonl: <k>. Nie są to nowe faktury.`
7. **Log.** The `status=` line gains ` recovered=<k>` when k > 0.

**Cases.** M = entries recorded in `state.json`; n = entries found.

| Case | What happens | Notifications |
|---|---|---|
| A. Tail lost (older copy restored); mark > line count | Rewind to the newest survivor, persisted; baseline mark (existing rule); the lost invoices are re-downloaded at ≤ 60 per run | Detection run: 1 recovery notification. Each later run with re-downloads: 1 recovery notification. Then normal. |
| B. Index emptied (n = 0) | Rewind to the start date | 1 per run for ⌈M / 60⌉ runs, each one summary line; never a per-invoice list |
| C. Lines lost from the middle (a merge) | Rewind to the newest survivor, which is at or near the checkpoint. The missing middle invoices are older and are **not** re-listed | 1 (detection, `Ponownie pobrane: 0.`). **Residual:** the invoices stay missing from the index. The report note tells the owner. The README says how to recover: delete `state.json` and `index.jsonl` together, which is the documented full re-download. |
| D. Duplicates or a torn tail | `entries.count` unchanged → no rewind | none beyond the existing torn-line note |
| E. `indexEntries` missing (a state written by an older build, or a rollback) | No check; the next checkpoint writes the field | none |
| F. Unannounced entries pending at the moment of a shrink | Their positions may drop below the mark | **Residual:** they are not announced individually. The detection notification and report note still say the index changed, so it is not silent. |
| G. Dry run | No check, nothing written | none |
| H. Failure after detection | Rewind already persisted; existing failure notification; report notes | The next successful run sends the recovery notification with `Ponownie pobrane: <k>.` |

**What this rule guarantees.**
- At most one notification per run.
- Never a per-invoice list of old invoices.
- Every shrink produces a notification or a report note. Cases C and F are the stated residuals.

**Placement and ADR-0015.**
- Both keys are optional. A missing key means "no check" or "no recovery in progress". `formats.json`'s `stateJson` and the `state` shape in `shapes-2026-12.json` still decode.
- `StoreTests.testWritesTheTypeScriptBytes` changes additively, with its reason stated.
- A rollback build ignores the keys and rewrites without them. That disables the check until the next new-build checkpoint, and re-downloads made by an older build are announced as new (at least once, which is safe).

### PR C2 — PDF, printing and notification clicks

#### 7.10 Blocks and pagination (Core)

```swift
public enum InvoiceBlock: Hashable, Sendable {
    case notices, title, section(InvoiceSectionPart), linesHeader(orders: Bool), line(Int), orderLine(Int),
         vat, total, issuerCaption, issuerField(Int)
}
public enum InvoiceSectionPart: Hashable, Sendable { case head(Int), tail(Int) }
public func invoiceBlocks(_ document: InvoiceDocument) -> [InvoiceBlock]
public struct PageBreaks: Equatable, Sendable { public let pages: [Range<Int>]; public let repeatsHeader: [Bool] }
public func paginate(heights: [Double], pageHeight: Double, headers: [Int: ClosedRange<Int>]) -> PageBreaks?
```

**`invoiceBlocks`** gives the document order of 7.5:
- `notices` (when any);
- `title`;
- `.section(.head(i))` for each head section;
- `linesHeader(orders: false)` and `.line(0..<n)`;
- `linesHeader(orders: true)` and `.orderLine(…)`;
- `vat` (when any rows);
- `total`;
- `.section(.tail(i))` for the tail sections before the issuer box;
- `issuerCaption` and `.issuerField(j)`, one block per issuer field, so a long footer paragraph is its own block;
- the remaining tail sections.

The C1 screen body switches to iterating `invoiceBlocks`, so the screen and the PDF share one order.

**`paginate`** is greedy and never splits a block.
- `headers` maps a header block index to the range of line blocks it heads.
- A page that starts inside such a range repeats that header, whose height counts against the page.
- A header block never ends a page: if the next line does not fit, the header moves to the next page.
- It returns nil when any block, plus its repeated header where it applies, is taller than `pageHeight`. The save or print then fails visibly (7.11). The caps make this unreachable, and a test proves it at the caps.

#### 7.11 PDF, print and notification clicks (App)

**Page.**
- A4, 595.28 × 841.89 pt, with 36 pt margins, so the content box is 523.28 × 769.89 pt.
- The footer band is 22 pt, so the page height for `paginate` is 747.89. Portrait only.

**Fonts.** System font only: 9 pt body, 8 pt captions, 14 pt title, and `.monospacedDigit()` for amounts.

**Footer** on every page (pinned, 7 pt, `.secondary`): `Numer KSeF <n> · Podgląd pliku XML z KSeF, nie oficjalna wizualizacja · Strona <x> z <y>`.

**`InvoicePDF.make(document:) throws -> Data`** (`App/InvoicePDF.swift`, `@MainActor`):
1. Measure each block's view at the content width with `ImageRenderer.render`. The closure reports the size without drawing.
2. Call `paginate`. If it returns nil → `Nie można przygotować PDF: część faktury nie mieści się na stronie.`
3. Render each page's `VStack` of block views with `.environment(\.colorScheme, .light)` into one PDF `CGContext` over a `CGDataConsumer` that writes into in-memory `Data`.
   - The auxiliary info is `nil`: no Title, Author, Subject, Keywords or Creator.
   - The page views contain no `Link`.
4. If the C2 spike shows that the text cannot be extracted, step 3 uses the fallback in section 6 instead.

**File name.** `pdfFileName(issueDate:invoiceNumber:ksefNumber:) -> String` lives in Core and gives `Faktura <YYYY-MM-DD> <numer>.pdf`.
- `<numer>` is `displayText(invoiceNumber, limit: 60)`, filtered:
  - Unicode letters and digits, space, `-`, `_`, `.`, `,`, `(` and `)` are kept;
  - everything else becomes `-`;
  - runs of `-` and of spaces collapse;
  - leading and trailing `.`, `-` and spaces are trimmed.
- An empty `<numer>` is replaced by the KSeF number.
- The whole name is at most 100 characters: `<numer>` is shortened to fit.
- A date that fails the pattern is left out (`Faktura <numer>.pdf`).

**Save.**
- `NSSavePanel` with the proposed name, `allowedContentTypes = [.pdf]` and no fixed folder.
- The file is written with `Data.write(to:options: .atomic)`.
- A failure shows an alert `Nie można zapisać PDF` with the error's description.

**Print.**
- `PDFDocument(data:)` of the same bytes, then `printOperation(for: A4 printInfo, scalingMode: .pageScaleNone, autoRotate: false)`, then `runModal(for: window, …)`.
- `jobTitle` = `Faktura <ksefNumber>`: validated, with no issuer text.

**While a PDF is being built,** the window shows `Przygotowywanie PDF…` and the toolbar is disabled.

**Notification clicks.**
- `RunOptions` gains a defaulted option, `notifyInvoices: (@Sendable (String, String, [String]) async throws -> Void)? = nil`. When it is set, `run()` calls it instead of `notify`, passing the KSeF numbers of the new invoices that this notification announces (`summary.saved`), in order and capped at 50. The failure notification passes `[]`. The pinned title and body are unchanged. The existing `notify` stays for the many existing callers.
- `Notifier.post(_:_:ksefNumbers:)` puts `userInfo["ksefNumbers"]` only when the list is non-empty.
- `Notifier` implements `userNotificationCenter(_:didReceive:withCompletionHandler:)`, which calls `invoiceRefs(fromUserInfo:)` (Core). That function:
  - keeps only `String` items that whole-match `ksefNumberPattern`;
  - caps at 50;
  - returns `.purchase` refs with no known URL.

  When the result is not empty, the notifier calls `WindowPresenter.showInvoice(refs, at: 0)`.
- **Stepping.** `‹` and `›` with `<i> z <n>` step through the refs. They are shown when there are two or more.
- **Delegate.** It is installed in `applicationWillFinishLaunching(_:)` when the settings are ready, so a click that launches the app is delivered. An unconfigured launch still never reaches the notification centre.

### 7.12 Persisted data and ADRs

- **Persisted data.** `state.json` gains `indexEntries` and `recoverUntil` (7.9). There is no cache, no PDF store, and no new file in the app folder or the snapshot. The notification `userInfo` is transient.
- **ADR-0020, Invoice viewer from the stored XML (C1; amended by C2 for the PDF fallback outcome).** Text in `0020-invoice-viewer.md`.
- **ADR-0021, The checkpoint records the index's entry count; a shrunk index is recovered loudly (C1).** Text in `0021-checkpoint-index-entries.md`.

### 7.13 Security checklist (each row has a test)

| Item | How it is met | Test (plan) |
|---|---|---|
| reject DOCTYPE | UTF-8 first, then a byte scan for `<!DOCTYPE`/`<!ENTITY`; parser aborts on every DTD callback; the three entity settings set explicitly | C1 T2: `testRefusesADoctypeBeforeParsing`, `testTheParserAbortsOnAnInternalEntity`, `testTheParserNeverReadsAnExternalEntity`, `testRefusesAnExternalDtd`, `testRefusesNonUtf8`, `testADoctypeInACommentIsRefused` |
| caps on size, depth, strings | `O_NOFOLLOW`+`fstat`; 5 MiB + 1 read; depth 32; 200 000 elements; 10 000 lines; 20 000 scalars; display limits; 50 per repeated section | C1 T4 `testRefusesAFileOverFiveMebibytes`; T2 `testRefusesDeepNesting`, `testRefusesTooManyElements`, `testRefusesTooManyLines`, `testCutsAHugeTextNode`; T3 `testCapsRepeatedSections` |
| no WebKit/XSLT/HTML | SwiftUI `Text(verbatim:)` only | C1 T2 `SourceCheckTests.testNoWebKitXsltOrHtmlInSources` (a grep over `widget/App`, `widget/Core`, `widget/Shared` via `#filePath`) |
| payment links inert | `LinkDoPlatnosci` and any URL-like value is plain text; no `URL` from XML; only the index or caller URL opens | C1 T3 `testPaymentLinksStayPlainText`; T5 `testRenderHostile` |
| PDF without links or metadata | no `Link` in page views; `auxiliaryInfo: nil`; app-owned titles | C2 T3 `testPdfPagesHaveNoAnnotations`, `testPdfCarriesNoInvoiceMetadata` |
| path from validated number and date | 7.1 steps 2–5; `file` never read | C1 T4 `testRefusesUnsafeNumbersAndDates`, `testNeverReadsTheIndexFileField` |
| symlinks, devices | `O_NOFOLLOW` + regular-file check on the open descriptor | C1 T4 `testRefusesASymlinkAtTheDerivedPath` |
| re-verify SHA-256 | before parsing | C1 T4 `testAChangedByteFailsTheHashAndIsNeverParsed` |
| index count beside the checkpoint, rewind loudly | 7.9 | C1 T1 (StoreTests: 7 new, 1 changed; RunTests: 4 new, 3 assertions changed; ReportTests: 1 new) |
| notification-click handling | `userInfo` holds only numbers, re-validated on click, looked up like any ref | C2 T5 `testInvoiceRefsFromUserInfoKeepOnlyValidNumbers`, `testRunPassesTheAnnouncedNumbers` |
| bidi, controls, look-alikes | `displayText`/`displayParagraphs`; one `Text` per value; isolates on composed values; issuer box; typed total | C1 T3 `testHostileValuesAreDisplaySafe`, `testALookAlikeTotalStaysInTheIssuerBox`; T5 `testRenderHostile` |
| no network or script | no `URLSession` in the viewer path; only `openLink` opens anything | C1 T2 source check also forbids `URLSession` in `InvoiceLocate.swift`, `InvoiceXml.swift` and `InvoiceDocument.swift` |
| temp files | XML read into memory, PDF built in memory, atomic write only to the chosen file | C2 T3 `testMakingAPdfWritesNoFiles` (a temp directory's contents and `NSTemporaryDirectory()` entries unchanged) |
| memory | one invoice at a time; ≤ 5 MiB; bounded tree | C1 T2 caps; C2 T2 `testTenThousandLinesPaginate` |

## 8. Testing

### 8.1 Fixtures

- **Location.** `widget/CoreTests/InvoiceFixtures/` is new and lies outside the frozen `Fixtures/`. It has a README stating:
  - "invented data, checksum-invalid NIPs, validated with xmllint against FA(3) 1-0E on 2026-12-17";
  - "readers must keep reading them".
- **Files.** Copies of `prc/fixtures/`: `fa3-vat.xml`, `fa3-kor.xml`, `fa3-eur.xml`, `fa3-full.xml`, `fa3-minimal.xml`, `fa3-zal.xml`, `fa3-roz.xml`, `fa3-gross.xml`.
- **Generated cases.** Hostile, other-version and other-root inputs are generated in test code, never committed.
- **Build.** `project.yml` adds `InvoiceFixtures/**` to the `KsefCoreTests` excludes. Tests load the files via `#filePath`, as `Support/Fixtures.swift` does.

### 8.2 Core tests

Listed with exact names and expected strings in the plans: C1 Tasks 1–4 and C2 Tasks 2 and 5.

### 8.3 App tests

Renders are made as in `SettingsRenderTests`: a never-shown window, `cacheDisplay`, and PNGs under `TEST_RUNNER_SETTINGS_RENDER_DIR`. No test touches `NSApp`, shows a window, a panel, a menu or a notification, or plays a sound.

- **C1.**
  - Renders of `InvoiceBody` for `fa3-full` (light and dark), `fa3-kor`, `fa3-eur`, `fa3-gross`, a hostile document, and 500 lines (the first screen).
  - Renders of `InvoiceView` in failure states: hash mismatch, sale pending, DOCTYPE.
  - `MenuItemsTests` with alternate items on a never-shown `NSMenu`.
  - `SummaryRenderTests` with clickable rows.
- **C2.** PDFKit assertions on `InvoicePDF.make`. The dark-mode test sets `.environment(\.colorScheme, .dark)` on the input view, and the output must still be light. Save and print panels are compile-only and go to the owner's list.

### 8.4 TEST environment

`FetchE2ETests` (C1) adds:
- after the existing download, `openInvoice` on the buyer's folder gives the sent number, `Faktura nr <iso(number)>` and `53,63 PLN`;
- on the seller's folder, the sale gives the same document.

There is no extra KSeF query. `SummaryProbeE2ETests` adds the same check for the correction (`Kwota korekty`) and the EUR invoice (`VAT w PLN` `98,42`). The draft's probe send of `fa3-full.xml` is cut: static NIPs cannot be sent from the random-NIP E2E identities, and xmllint already validates the fixture.

## 9. Task breakdown

| PR | Task | Size | Verified headlessly |
|---|---|---|---|
| C1 | 1. Index count and recovery (7.9) | M | Store and run tests, goldens |
| C1 | 2. Safe XML reader and the source check (7.3) | M | hostile inputs, caps, dispatch |
| C1 | 3. Formatting and display model (7.4–7.7) | L | every fixture's model |
| C1 | 4. Locate and verify; widget link match (7.1) | M | path, file, hash, index lookups |
| C1 | 5. Viewer window and renders (7.8) | L | renders; the shell compiles |
| C1 | 6. Entry points: menu, widget link, summary rows (7.2) | M | menu items, routing helper |
| C1 | 7. E2E assertions on TEST | S | FetchE2E and probe once |
| C1 | 8. Docs, ADRs, one app build | S | clean build, pluginkit |
| C2 | 1. Spike: PDF text and metadata | S | a throwaway test |
| C2 | 2. Blocks and pagination (7.10) | M | page ranges |
| C2 | 3. PDF maker (7.11) | M–L | PDFKit assertions |
| C2 | 4. Save, print, toolbar | S | compile only |
| C2 | 5. Notification clicks (7.11) | M | run passes numbers; userInfo helper |
| C2 | 6. Docs, ADR amendment, one app build | S | clean build |

## 10. Risks

- **Coverage.** The model may still miss data in real invoices; the unknown-element notice and **Otwórz w KSeF** make that visible.
- **Only FA(3) is verified.** Older FA(2) invoices in the owner's folder render best-effort with a notice.
- **PDF text extraction** may fail (C2 spike); the fallback costs about a day.
- **Preview auto-linking** may make URL-like text in a saved PDF clickable (UNCONFIRMED, owner check).
- **Notification click while the app is quit** may not reach `didReceive` (UNCONFIRMED); it then only activates the app.
- **Strict refusals.** A real invoice with a DOCTYPE or a non-UTF-8 encoding is refused. Both fallbacks remain.
- **P16 residuals** (7.9, cases C and F) are stated in the report and in ADR-0021.
- **Build.** Each app build registers a second copy with macOS (existing rule).

## 11. Only the owner can verify

1. A menu row opens the viewer; holding ⌥ shows `… — w KSeF`, which opens the page. (C1)
2. A widget click opens the viewer, or opens the KSeF page for an invoice missing from the index. (C1)
3. A summary row opens a purchase and a sale. A sale not yet downloaded shows the orange message, and the context menu's `Otwórz w KSeF` works. (C1)
4. Their real invoices look right, including any FA(2) ones from before February 2026 (best-effort, with the notice), and the "not shown" notice appears rarely. (C1)
5. After an index loss (only if one happens), the recovery notification and the report line read as specified. (C1)
6. Clicking a new-invoice notification opens the viewer, including when the app was quit. With several invoices, `‹ ›` steps through them. (C2)
7. **Zapisz PDF…** proposes `Faktura <data> <numer>.pdf`, and the file opens in Preview. Its text is selectable, and URL-like text is not clickable (or report it). **Drukuj…** prints the same pages. (C2)

## 12. Assumptions the owner can overturn

Defaults from the draft's six owner questions, kept by the orchestrator:

1. A menu or widget click opens the viewer. The KSeF page opens through ⌥ and through the viewer's button.
2. A save panel opens each time; nothing is written into the invoice folder.
3. Both purchases and sales from day one.
4. The KSeF number and link appear as text; no QR code.
5. Several invoices from one notification are stepped through in one window with `‹ ›`.
6. A file that fails the safety checks shows no preview, only the Finder and KSeF buttons.

Further assumptions, not verifiable offline:

7. FA_RR and PEF documents do not use the root `Faktura`. If one does, it gets the "other version" notice rather than the "unsupported" state.
8. KSeF never serves an invoice with a DOCTYPE or a non-UTF-8 encoding.
9. Quartz adds no invoice data to the PDF metadata (the C2 spike pins this).

## 13. Open questions

For the orchestrator:
1. `5265877635`, used throughout the existing tests (for example `RunTests` settings, `MenuItemsTests` and the `StoreTests` KSeF numbers), is a checksum-valid NIP. The new fixtures avoid it. Should a cleanup replace it?
2. Is a recovery notification on every recovery run acceptable (case B: ⌈M/60⌉ runs), or should only the detection run notify and later runs write report notes only? This spec picks one per run, because otherwise a recovery that starts with a failed run would never be announced.

For the owner: none beyond section 12.

## 14. Appendix A — schema reconciliation (FA(3) 1-0E)

### A.1 Every child of every container the builder enters

Generated by `scripts/appendix.py` from the XSD dump.
- **Occurs** is the element's own occurrence.
- **Group** names the enclosing `choice`, or optional `sequence`, within its parent (`choice[0..1]` = at most one of the alternatives).
- **Facets** are the effective ones (the derived type's facet wins).
- **Viewer** gives the class, then the label or the rule.

| Path (from `Faktura`) | Type | Occurs | Group | Facets (effective) | Viewer |
|---|---|---|---|---|---|
| `Faktura/Naglowek` | TNaglowek | 1..1 |  |  | read — technical block |
| `Faktura/Podmiot1` | inline | 1..1 |  |  | read — `Sprzedawca` |
| `Faktura/Podmiot2` | inline | 1..1 |  |  | read — `Nabywca` |
| `Faktura/Podmiot3` | inline | 0..100 |  |  | read — `Podmiot trzeci`, cap 50 |
| `Faktura/PodmiotUpowazniony` | inline | 0..1 |  |  | noticed |
| `Faktura/Fa` | inline | 1..1 |  |  | read |
| `Faktura/Stopka` | inline | 0..1 |  |  | read |
| `Faktura/Zalacznik` | inline | 0..1 |  |  | noticed — own notice |
| `Faktura/Naglowek/KodFormularza` | inline | 1..1 |  |  | read — dispatch (`@kodSystemowy`); `Schemat` = `<kodSystemowy>, wersja <wersjaSchemy>` |
| `Faktura/Naglowek/WariantFormularza` | inline byte | 1..1 |  |  | silent |
| `Faktura/Naglowek/DataWytworzeniaFa` | inline TDataCzas | 1..1 |  |  | read — `Wytworzono` (Warsaw `DD.MM.YYYY HH:mm`) |
| `Faktura/Naglowek/SystemInfo` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `Program wystawcy` |
| `Faktura/Podmiot1/PrefiksPodatnika` | TKodyKrajowUE | 0..1 |  |  | read — prefix of the `NIP` value |
| `Faktura/Podmiot1/NrEORI` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `EORI` |
| `Faktura/Podmiot1/DaneIdentyfikacyjne` | TPodmiot1 | 1..1 |  |  | read |
| `Faktura/Podmiot1/Adres` | TAdres | 1..1 |  |  | read — `Adres` |
| `Faktura/Podmiot1/AdresKoresp` | inline | 0..1 |  |  | read — `Adres korespondencyjny` |
| `Faktura/Podmiot1/DaneKontaktowe` | inline | 0..3 |  |  | read — each of up to 3) |
| `Faktura/Podmiot1/StatusInfoPodatnika` | TStatusInfoPodatnika | 0..1 |  |  | read — `Status` (labels in A.2) |
| `Faktura/Podmiot1/DaneIdentyfikacyjne/NIP` | TNrNIP | 1..1 |  | pattern=[1-9]((\d[1-9])\|([1-9]\d))\d{7} | read — `NIP` |
| `Faktura/Podmiot1/DaneIdentyfikacyjne/Nazwa` | TZnakowy512 | 1..1 |  | minLength=1; maxLength=512 | read — party name (fallback `NIP <nip>` / `Sprzedawca bez nazwy`) |
| `Faktura/Podmiot2/NrEORI` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `EORI` |
| `Faktura/Podmiot2/DaneIdentyfikacyjne` | TPodmiot2 | 1..1 |  |  | read |
| `Faktura/Podmiot2/Adres` | TAdres | 0..1 |  |  | read — `Adres` |
| `Faktura/Podmiot2/AdresKoresp` | TAdres | 0..1 |  |  | read — `Adres korespondencyjny` |
| `Faktura/Podmiot2/DaneKontaktowe` | inline | 0..3 |  |  | read — each of up to 3) |
| `Faktura/Podmiot2/NrKlienta` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `Numer klienta` |
| `Faktura/Podmiot2/IDNabywcy` | inline token | 0..1 |  | minLength=1; maxLength=32 | silent |
| `Faktura/Podmiot2/JST` | inline integer | 1..1 |  |  | silent |
| `Faktura/Podmiot2/GV` | inline integer | 1..1 |  |  | silent |
| `Faktura/Podmiot2/DaneIdentyfikacyjne/NIP` | TNrNIP | 1..1 | choice[1..1] | pattern=[1-9]((\d[1-9])\|([1-9]\d))\d{7} | read — `NIP` |
| `Faktura/Podmiot2/DaneIdentyfikacyjne/KodUE` | TKodyKrajowUE | 1..1 | choice[1..1] |  | read — `Numer VAT UE` = `<KodUE><NrVatUE>` |
| `Faktura/Podmiot2/DaneIdentyfikacyjne/NrVatUE` | TNrVatUE | 1..1 | choice[1..1] | pattern=(\d\|[A-Z]\|\+\|\*){1,12} | read — with `KodUE` |
| `Faktura/Podmiot2/DaneIdentyfikacyjne/KodKraju` | TKodKraju | 0..1 | choice[1..1] |  | read — `Identyfikator podatkowy` = `<KodKraju> <NrID>` |
| `Faktura/Podmiot2/DaneIdentyfikacyjne/NrID` | inline string | 1..1 | choice[1..1] | minLength=1; maxLength=50 | read — `Identyfikator podatkowy` |
| `Faktura/Podmiot2/DaneIdentyfikacyjne/BrakID` | TWybor1 | 1..1 | choice[1..1] |  | read — `Identyfikator` = `brak` |
| `Faktura/Podmiot2/DaneIdentyfikacyjne/Nazwa` | TZnakowy512 | 1..1 | sequence[0..1] | minLength=1; maxLength=512 | read — party name (fallback `Nabywca bez nazwy` / `Podmiot bez nazwy`) |
| `Faktura/Podmiot3/IDNabywcy` | inline token | 0..1 |  | minLength=1; maxLength=32 | silent |
| `Faktura/Podmiot3/NrEORI` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `EORI` |
| `Faktura/Podmiot3/DaneIdentyfikacyjne` | TPodmiot3 | 1..1 |  |  | read |
| `Faktura/Podmiot3/Adres` | TAdres | 0..1 |  |  | read — `Adres` |
| `Faktura/Podmiot3/AdresKoresp` | TAdres | 0..1 |  |  | read — `Adres korespondencyjny` |
| `Faktura/Podmiot3/DaneKontaktowe` | inline | 0..3 |  |  | read — each of up to 3) |
| `Faktura/Podmiot3/Rola` | TRolaPodmiotu3 | 1..1 | choice[1..1] |  | read — `Rola` (labels in A.2) |
| `Faktura/Podmiot3/RolaInna` | TWybor1 | 1..1 | choice[1..1] |  | silent |
| `Faktura/Podmiot3/OpisRoli` | TZnakowy | 1..1 | choice[1..1] | minLength=1; maxLength=256 | read — `Rola` = the text |
| `Faktura/Podmiot3/Udzial` | TProcentowy | 0..1 |  | totalDigits=9; fractionDigits=6 | read — `Udział` = `<n>%` |
| `Faktura/Podmiot3/NrKlienta` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `Numer klienta` |
| `Faktura/Podmiot3/DaneIdentyfikacyjne/NIP` | TNrNIP | 1..1 | choice[1..1] | pattern=[1-9]((\d[1-9])\|([1-9]\d))\d{7} | read — `NIP` |
| `Faktura/Podmiot3/DaneIdentyfikacyjne/IDWew` | TNIPIdWew | 1..1 | choice[1..1] | minLength=1; maxLength=20; pattern=[1-9]((\d[1-9])\|([1-9]\d))\d{7}-\d{5} | read — `Identyfikator wewnętrzny` |
| `Faktura/Podmiot3/DaneIdentyfikacyjne/KodUE` | TKodyKrajowUE | 1..1 | choice[1..1] |  | read — `Numer VAT UE` = `<KodUE><NrVatUE>` |
| `Faktura/Podmiot3/DaneIdentyfikacyjne/NrVatUE` | TNrVatUE | 1..1 | choice[1..1] | pattern=(\d\|[A-Z]\|\+\|\*){1,12} | read — with `KodUE` |
| `Faktura/Podmiot3/DaneIdentyfikacyjne/KodKraju` | TKodKraju | 0..1 | choice[1..1] |  | read — `Identyfikator podatkowy` = `<KodKraju> <NrID>` |
| `Faktura/Podmiot3/DaneIdentyfikacyjne/NrID` | inline string | 1..1 | choice[1..1] | minLength=1; maxLength=50 | read — `Identyfikator podatkowy` |
| `Faktura/Podmiot3/DaneIdentyfikacyjne/BrakID` | TWybor1 | 1..1 | choice[1..1] |  | read — `Identyfikator` = `brak` |
| `Faktura/Podmiot3/DaneIdentyfikacyjne/Nazwa` | TZnakowy512 | 1..1 | sequence[0..1] | minLength=1; maxLength=512 | read — party name (fallback `Nabywca bez nazwy` / `Podmiot bez nazwy`) |
| `Faktura/Fa/KodWaluty` | TKodWaluty | 1..1 |  |  | read — currency of every amount |
| `Faktura/Fa/P_1` | TDataT | 1..1 |  |  | read — `Data wystawienia` |
| `Faktura/Fa/P_1M` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `Miejsce wystawienia` |
| `Faktura/Fa/P_2` | TZnakowy | 1..1 |  | minLength=1; maxLength=256 | read — title `<rodzaj> nr <P_2>` |
| `Faktura/Fa/WZ` | TZnakowy | 0..1000 |  | minLength=1; maxLength=256 | read — `Dokumenty WZ` (joined, cap 50) |
| `Faktura/Fa/P_6` | TDataT | 1..1 | choice[0..1] |  | read — `Data dostawy lub wykonania usługi` (ZAL, KOR_ZAL: `Data otrzymania zapłaty`) |
| `Faktura/Fa/OkresFa` | inline | 1..1 | choice[0..1] |  | read — `Okres` = `<od> – <do>` |
| `Faktura/Fa/P_13_1` | TKwotowy | 1..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `23% lub 22%`, `Netto` |
| `Faktura/Fa/P_14_1` | TKwotowy | 1..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `23% lub 22%`, `VAT` |
| `Faktura/Fa/P_14_1W` | TKwotowy | 0..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `23% lub 22%`, `VAT w PLN` |
| `Faktura/Fa/P_13_2` | TKwotowy | 1..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `8% lub 7%`, `Netto` |
| `Faktura/Fa/P_14_2` | TKwotowy | 1..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `8% lub 7%`, `VAT` |
| `Faktura/Fa/P_14_2W` | TKwotowy | 0..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `8% lub 7%`, `VAT w PLN` |
| `Faktura/Fa/P_13_3` | TKwotowy | 1..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `5%`, `Netto` |
| `Faktura/Fa/P_14_3` | TKwotowy | 1..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `5%`, `VAT` |
| `Faktura/Fa/P_14_3W` | TKwotowy | 0..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `5%`, `VAT w PLN` |
| `Faktura/Fa/P_13_4` | TKwotowy | 1..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `ryczałt dla taksówek`, `Netto` |
| `Faktura/Fa/P_14_4` | TKwotowy | 1..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `ryczałt dla taksówek`, `VAT` |
| `Faktura/Fa/P_14_4W` | TKwotowy | 0..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `ryczałt dla taksówek`, `VAT w PLN` |
| `Faktura/Fa/P_13_5` | TKwotowy | 1..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `procedura OSS`, `Netto` |
| `Faktura/Fa/P_14_5` | TKwotowy | 0..1 | sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `procedura OSS`, `VAT` |
| `Faktura/Fa/P_13_6_1` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `0% (kraj)`, `Netto` only |
| `Faktura/Fa/P_13_6_2` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `0% (WDT)`, `Netto` only |
| `Faktura/Fa/P_13_6_3` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `0% (eksport)`, `Netto` only |
| `Faktura/Fa/P_13_7` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `zwolnione`, `Netto` only |
| `Faktura/Fa/P_13_8` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `poza krajem`, `Netto` only |
| `Faktura/Fa/P_13_9` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `usługi art. 100 ust. 1 pkt 4`, `Netto` only |
| `Faktura/Fa/P_13_10` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `odwrotne obciążenie`, `Netto` only |
| `Faktura/Fa/P_13_11` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — VAT summary row `procedura marży`, `Netto` only |
| `Faktura/Fa/P_15` | TKwotowy | 1..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — total (label by kind, 7.3 block 11) |
| `Faktura/Fa/KursWalutyZ` | TIlosci | 0..1 |  | totalDigits=22; fractionDigits=6; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,6})? | read — `Kurs waluty` (total block) |
| `Faktura/Fa/Adnotacje` | inline | 1..1 |  |  | read |
| `Faktura/Fa/RodzajFaktury` | TRodzajFaktury | 1..1 |  | minLength=1; maxLength=256 | read — title (A.2) |
| `Faktura/Fa/PrzyczynaKorekty` | TZnakowy | 0..1 | sequence[0..1] | minLength=1; maxLength=256 | read — `Przyczyna korekty` |
| `Faktura/Fa/TypKorekty` | TTypKorekty | 0..1 | sequence[0..1] |  | read — `Skutek korekty` (A.2) |
| `Faktura/Fa/DaneFaKorygowanej` | inline | 1..50000 | sequence[0..1] |  | read — cap 50 |
| `Faktura/Fa/OkresFaKorygowanej` | TZnakowy | 0..1 | sequence[0..1] | minLength=1; maxLength=256 | read — `Okres, którego dotyczy korekta` |
| `Faktura/Fa/NrFaKorygowany` | TZnakowy | 0..1 | sequence[0..1] | minLength=1; maxLength=256 | read — `Poprawny numer faktury korygowanej` |
| `Faktura/Fa/Podmiot1K` | inline | 0..1 | sequence[0..1] |  | noticed |
| `Faktura/Fa/Podmiot2K` | inline | 0..101 | sequence[0..1] |  | noticed |
| `Faktura/Fa/P_15ZK` | TKwotowy | 1..1 | sequence[0..1] in sequence[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — `Kwota przed korektą` |
| `Faktura/Fa/KursWalutyZK` | TIlosci | 0..1 | sequence[0..1] in sequence[0..1] | totalDigits=22; fractionDigits=6; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,6})? | read — `Kurs waluty przed korektą` |
| `Faktura/Fa/ZaliczkaCzesciowa` | inline | 0..31 |  |  | noticed |
| `Faktura/Fa/FP` | TWybor1 | 0..1 |  |  | read — flag `faktura do paragonu` |
| `Faktura/Fa/TP` | TWybor1 | 0..1 |  |  | read — flag `powiązania między nabywcą a dostawcą` |
| `Faktura/Fa/DodatkowyOpis` | TKluczWartosc | 0..10000 |  |  | read — issuer box, cap 50 |
| `Faktura/Fa/FakturaZaliczkowa` | inline | 0..100 |  |  | read — `Faktura zaliczkowa`, cap 50 |
| `Faktura/Fa/ZwrotAkcyzy` | TWybor1 | 0..1 |  |  | silent |
| `Faktura/Fa/FaWiersz` | inline | 0..10000 |  |  | read — lines |
| `Faktura/Fa/Rozliczenie` | inline | 0..1 |  |  | read |
| `Faktura/Fa/Platnosc` | inline | 0..1 |  |  | read |
| `Faktura/Fa/WarunkiTransakcji` | inline | 0..1 |  |  | read |
| `Faktura/Fa/Zamowienie` | inline | 0..1 |  |  | read — order lines (ZAL, KOR_ZAL) |
| `Faktura/Fa/OkresFa/P_6_Od` | TDataT | 1..1 |  |  | read |
| `Faktura/Fa/OkresFa/P_6_Do` | TDataT | 1..1 |  |  | read |
| `Faktura/Fa/Adnotacje/P_16` | TWybor1_2 | 1..1 |  |  | read — flag `metoda kasowa` when 1 |
| `Faktura/Fa/Adnotacje/P_17` | TWybor1_2 | 1..1 |  |  | read — flag `samofakturowanie` when 1 |
| `Faktura/Fa/Adnotacje/P_18` | TWybor1_2 | 1..1 |  |  | read — flag `odwrotne obciążenie` when 1 |
| `Faktura/Fa/Adnotacje/P_18A` | TWybor1_2 | 1..1 |  |  | read — flag `mechanizm podzielonej płatności` when 1 |
| `Faktura/Fa/Adnotacje/Zwolnienie` | inline | 1..1 |  |  | read |
| `Faktura/Fa/Adnotacje/NoweSrodkiTransportu` | inline | 1..1 |  |  | read |
| `Faktura/Fa/Adnotacje/P_23` | TWybor1_2 | 1..1 |  |  | read — flag `procedura trójstronna uproszczona` when 1 |
| `Faktura/Fa/Adnotacje/PMarzy` | inline | 1..1 |  |  | read |
| `Faktura/Fa/Adnotacje/Zwolnienie/P_19` | TWybor1 | 1..1 | choice[1..1] |  | read — flag `zwolnienie z VAT` |
| `Faktura/Fa/Adnotacje/Zwolnienie/P_19A` | TZnakowy | 1..1 | choice[1..1] in choice[1..1] | minLength=1; maxLength=256 | read — basis (A.2) |
| `Faktura/Fa/Adnotacje/Zwolnienie/P_19B` | TZnakowy | 1..1 | choice[1..1] in choice[1..1] | minLength=1; maxLength=256 | read — basis (A.2) |
| `Faktura/Fa/Adnotacje/Zwolnienie/P_19C` | TZnakowy | 1..1 | choice[1..1] in choice[1..1] | minLength=1; maxLength=256 | read — basis (A.2) |
| `Faktura/Fa/Adnotacje/Zwolnienie/P_19N` | TWybor1 | 1..1 | choice[1..1] |  | silent |
| `Faktura/Fa/Adnotacje/NoweSrodkiTransportu/P_22` | TWybor1 | 1..1 | choice[1..1] |  | read — flag `wewnątrzwspólnotowa dostawa nowych środków transportu` |
| `Faktura/Fa/Adnotacje/NoweSrodkiTransportu/P_42_5` | TWybor1_2 | 1..1 | choice[1..1] |  | read — flag `obowiązek z art. 42 ust. 5 ustawy` when 1 |
| `Faktura/Fa/Adnotacje/NoweSrodkiTransportu/NowySrodekTransportu` | inline | 1..10000 | choice[1..1] |  | noticed |
| `Faktura/Fa/Adnotacje/NoweSrodkiTransportu/P_22N` | TWybor1 | 1..1 | choice[1..1] |  | silent |
| `Faktura/Fa/Adnotacje/PMarzy/P_PMarzy` | TWybor1 | 1..1 | choice[1..1] |  | read — flag `procedura marży` when no kind is given |
| `Faktura/Fa/Adnotacje/PMarzy/P_PMarzy_2` | TWybor1 | 1..1 | choice[1..1] in choice[1..1] |  | read — flag (A.2) |
| `Faktura/Fa/Adnotacje/PMarzy/P_PMarzy_3_1` | TWybor1 | 1..1 | choice[1..1] in choice[1..1] |  | read — flag (A.2) |
| `Faktura/Fa/Adnotacje/PMarzy/P_PMarzy_3_2` | TWybor1 | 1..1 | choice[1..1] in choice[1..1] |  | read — flag (A.2) |
| `Faktura/Fa/Adnotacje/PMarzy/P_PMarzy_3_3` | TWybor1 | 1..1 | choice[1..1] in choice[1..1] |  | read — flag (A.2) |
| `Faktura/Fa/Adnotacje/PMarzy/P_PMarzyN` | TWybor1 | 1..1 | choice[1..1] |  | silent |
| `Faktura/Fa/DaneFaKorygowanej/DataWystFaKorygowanej` | TDataT | 1..1 |  |  | read — `Faktura korygowana` = `<nr> z <data>` |
| `Faktura/Fa/DaneFaKorygowanej/NrFaKorygowanej` | TZnakowy | 1..1 |  | minLength=1; maxLength=256 | read — with the date |
| `Faktura/Fa/DaneFaKorygowanej/NrKSeF` | TWybor1 | 1..1 | choice[1..1] |  | silent |
| `Faktura/Fa/DaneFaKorygowanej/NrKSeFFaKorygowanej` | TNumerKSeF | 1..1 | choice[1..1] | pattern=([1-9]((\d[1-9])\|([1-9]\d))\d{7}\|M\d{9}\|[A-Z]{3}\d{7})-(20[2-9][0-9]\|2[1-9][0-9]{2}\|[3-9][0-9]{3})(0[1-9]\|1[0-2])(0[1-9]\|[1-2][0-9]\|3[0-1])-([0-9A-F]{6})-?([0-9A-F]{6})-([0-9A-F]{2}) | read — `Numer KSeF faktury korygowanej` (display only) |
| `Faktura/Fa/DaneFaKorygowanej/NrKSeFN` | TWybor1 | 1..1 | choice[1..1] |  | read — `Numer KSeF faktury korygowanej` = `faktura spoza KSeF` |
| `Faktura/Fa/DodatkowyOpis/NrWiersza` | TNaturalny | 0..1 |  |  | read — `(poz. <n>)` after the key |
| `Faktura/Fa/DodatkowyOpis/Klucz` | TZnakowy | 1..1 |  | minLength=1; maxLength=256 | read — issuer key |
| `Faktura/Fa/DodatkowyOpis/Wartosc` | TZnakowy | 1..1 |  | minLength=1; maxLength=256 | read — issuer value |
| `Faktura/Fa/FakturaZaliczkowa/NrKSeFZN` | TWybor1 | 1..1 | choice[1..1] |  | silent |
| `Faktura/Fa/FakturaZaliczkowa/NrFaZaliczkowej` | TZnakowy | 1..1 | choice[1..1] | minLength=1; maxLength=256 | read — `<nr> (spoza KSeF)` |
| `Faktura/Fa/FakturaZaliczkowa/NrKSeFFaZaliczkowej` | TNumerKSeF | 1..1 | choice[1..1] | pattern=([1-9]((\d[1-9])\|([1-9]\d))\d{7}\|M\d{9}\|[A-Z]{3}\d{7})-(20[2-9][0-9]\|2[1-9][0-9]{2}\|[3-9][0-9]{3})(0[1-9]\|1[0-2])(0[1-9]\|[1-2][0-9]\|3[0-1])-([0-9A-F]{6})-?([0-9A-F]{6})-([0-9A-F]{2}) | read — the KSeF number (display only) |
| `Faktura/Fa/FaWiersz/NrWierszaFa` | TNaturalny | 1..1 |  |  | read — `Lp.` |
| `Faktura/Fa/FaWiersz/UU_ID` | TZnakowy50 | 0..1 |  | minLength=1; maxLength=50 | silent |
| `Faktura/Fa/FaWiersz/P_6A` | TDataT | 0..1 |  |  | read — details `data <DD.MM.YYYY>` |
| `Faktura/Fa/FaWiersz/P_7` | TZnakowy512 | 0..1 |  | minLength=1; maxLength=512 | read — `Nazwa` |
| `Faktura/Fa/FaWiersz/Indeks` | TZnakowy50 | 0..1 |  | minLength=1; maxLength=50 | read — details |
| `Faktura/Fa/FaWiersz/GTIN` | TZnakowy20 | 0..1 |  | minLength=1; maxLength=20 | read — details |
| `Faktura/Fa/FaWiersz/PKWiU` | TZnakowy50 | 0..1 |  | minLength=1; maxLength=50 | read — details |
| `Faktura/Fa/FaWiersz/CN` | TZnakowy50 | 0..1 |  | minLength=1; maxLength=50 | read — details |
| `Faktura/Fa/FaWiersz/PKOB` | TZnakowy50 | 0..1 |  | minLength=1; maxLength=50 | read — details |
| `Faktura/Fa/FaWiersz/P_8A` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `J.m.` |
| `Faktura/Fa/FaWiersz/P_8B` | TIlosci | 0..1 |  | totalDigits=22; fractionDigits=6; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,6})? | read — `Ilość` |
| `Faktura/Fa/FaWiersz/P_9A` | TKwotowy2 | 0..1 |  | totalDigits=22; fractionDigits=8; pattern=-?([1-9]\d{0,13}\|0)(\.\d{1,8})? | read — `Cena jedn. netto` |
| `Faktura/Fa/FaWiersz/P_9B` | TKwotowy2 | 0..1 |  | totalDigits=22; fractionDigits=8; pattern=-?([1-9]\d{0,13}\|0)(\.\d{1,8})? | read — `Cena jedn. brutto` |
| `Faktura/Fa/FaWiersz/P_10` | TKwotowy2 | 0..1 |  | totalDigits=22; fractionDigits=8; pattern=-?([1-9]\d{0,13}\|0)(\.\d{1,8})? | read — `Rabat` (amount) |
| `Faktura/Fa/FaWiersz/P_11` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — `Wartość netto` |
| `Faktura/Fa/FaWiersz/P_11A` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — `Wartość brutto` |
| `Faktura/Fa/FaWiersz/P_11Vat` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — details `VAT <kwota>` |
| `Faktura/Fa/FaWiersz/P_12` | TStawkaPodatku | 0..1 |  | minLength=1; maxLength=256 | read — `Stawka` (A.2) |
| `Faktura/Fa/FaWiersz/P_12_XII` | TProcentowy | 0..1 |  | totalDigits=9; fractionDigits=6 | read — `Stawka` = `<n>% (OSS)` |
| `Faktura/Fa/FaWiersz/P_12_Zal_15` | TWybor1 | 0..1 |  |  | read — details `zał. 15` |
| `Faktura/Fa/FaWiersz/KwotaAkcyzy` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — details `akcyza <kwota>` |
| `Faktura/Fa/FaWiersz/GTU` | TGTU | 0..1 |  | minLength=1; maxLength=256 | read — details (code) |
| `Faktura/Fa/FaWiersz/Procedura` | TOznaczenieProcedury | 0..1 |  | minLength=1; maxLength=256 | read — details (code) |
| `Faktura/Fa/FaWiersz/KursWaluty` | TIlosci | 0..1 |  | totalDigits=22; fractionDigits=6; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,6})? | read — details `kurs <x>` |
| `Faktura/Fa/FaWiersz/StanPrzed` | TWybor1 | 0..1 |  |  | read — row marked `przed korektą` |
| `Faktura/Fa/Rozliczenie/Obciazenia` | inline | 0..100 |  |  | read — issuer box `Obciążenie`, cap 50 |
| `Faktura/Fa/Rozliczenie/SumaObciazen` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — `Suma obciążeń` (total block) |
| `Faktura/Fa/Rozliczenie/Odliczenia` | inline | 0..100 |  |  | read — issuer box `Odliczenie`, cap 50 |
| `Faktura/Fa/Rozliczenie/SumaOdliczen` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — `Suma odliczeń` (total block) |
| `Faktura/Fa/Rozliczenie/DoZaplaty` | TKwotowy | 1..1 | choice[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — `Do zapłaty` (total block) |
| `Faktura/Fa/Rozliczenie/DoRozliczenia` | TKwotowy | 1..1 | choice[0..1] | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — `Do rozliczenia` (total block) |
| `Faktura/Fa/Rozliczenie/Obciazenia/Kwota` | TKwotowy | 1..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read |
| `Faktura/Fa/Rozliczenie/Obciazenia/Powod` | TZnakowy | 1..1 |  | minLength=1; maxLength=256 | read |
| `Faktura/Fa/Rozliczenie/Odliczenia/Kwota` | TKwotowy | 1..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read |
| `Faktura/Fa/Rozliczenie/Odliczenia/Powod` | TZnakowy | 1..1 |  | minLength=1; maxLength=256 | read |
| `Faktura/Fa/Platnosc/Zaplacono` | TWybor1 | 1..1 | choice[0..1] |  | read — `Zapłacono` = `tak, <data>` |
| `Faktura/Fa/Platnosc/DataZaplaty` | TData | 1..1 | choice[0..1] |  | read — with `Zaplacono` |
| `Faktura/Fa/Platnosc/ZnacznikZaplatyCzesciowej` | TWybor1_2 | 1..1 | choice[0..1] |  | read — `Zapłacono` (A.2) |
| `Faktura/Fa/Platnosc/ZaplataCzesciowa` | inline | 1..100 | choice[0..1] |  | read — `Zapłata częściowa`, cap 50 |
| `Faktura/Fa/Platnosc/TerminPlatnosci` | inline | 0..100 |  |  | read — `Termin płatności`, cap 50 |
| `Faktura/Fa/Platnosc/FormaPlatnosci` | TFormaPlatnosci | 1..1 | choice[0..1] |  | read — `Forma płatności` (A.2) |
| `Faktura/Fa/Platnosc/PlatnoscInna` | TWybor1 | 1..1 | choice[0..1] |  | silent |
| `Faktura/Fa/Platnosc/OpisPlatnosci` | TZnakowy | 1..1 | choice[0..1] | minLength=1; maxLength=256 | read — `Forma płatności` = `inna: <opis>` |
| `Faktura/Fa/Platnosc/RachunekBankowy` | TRachunekBankowy | 0..100 |  |  | read — cap 50 |
| `Faktura/Fa/Platnosc/RachunekBankowyFaktora` | TRachunekBankowy | 0..20 |  |  | read — cap 50 |
| `Faktura/Fa/Platnosc/Skonto` | inline | 0..1 |  |  | read — `Skonto` |
| `Faktura/Fa/Platnosc/LinkDoPlatnosci` | inline token | 0..1 |  | minLength=1; maxLength=512; pattern=(https?)://([a-zA-Z0-9][a-zA-Z0-9-]*\.)+[a-zA-Z]{2,}(:[0-9]{1,5})?(/[^\s?#]*)?\?([^#\s]*&)?IPKSeF=[0-9]{3}[a-zA-Z0-9]{10}(&[^#\s]*)?(#.*)? | read — `Link do płatności (nieaktywny)`, plain text |
| `Faktura/Fa/Platnosc/IPKSeF` | inline token | 0..1 |  | minLength=1; maxLength=13; pattern=[0-9]{3}[a-zA-Z0-9]{10} | read — `Identyfikator płatności KSeF` |
| `Faktura/Fa/Platnosc/ZaplataCzesciowa/KwotaZaplatyCzesciowej` | TKwotowy | 1..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read |
| `Faktura/Fa/Platnosc/ZaplataCzesciowa/DataZaplatyCzesciowej` | TData | 1..1 |  |  | read |
| `Faktura/Fa/Platnosc/ZaplataCzesciowa/FormaPlatnosci` | TFormaPlatnosci | 1..1 | choice[0..1] |  | read — A.2) |
| `Faktura/Fa/Platnosc/ZaplataCzesciowa/PlatnoscInna` | TWybor1 | 1..1 | choice[0..1] |  | silent |
| `Faktura/Fa/Platnosc/ZaplataCzesciowa/OpisPlatnosci` | TZnakowy | 1..1 | choice[0..1] | minLength=1; maxLength=256 | read |
| `Faktura/Fa/Platnosc/TerminPlatnosci/Termin` | TData | 0..1 | sequence[0..1] |  | read |
| `Faktura/Fa/Platnosc/TerminPlatnosci/TerminOpis` | inline | 0..1 | sequence[0..1] |  | read |
| `Faktura/Fa/Platnosc/TerminPlatnosci/TerminOpis/Ilosc` | xsd:integer | 1..1 |  |  | read |
| `Faktura/Fa/Platnosc/TerminPlatnosci/TerminOpis/Jednostka` | TZnakowy50 | 1..1 |  | minLength=1; maxLength=50 | read |
| `Faktura/Fa/Platnosc/TerminPlatnosci/TerminOpis/ZdarzeniePoczatkowe` | TZnakowy | 1..1 |  | minLength=1; maxLength=256 | read |
| `Faktura/Fa/Platnosc/RachunekBankowy/NrRB` | TNrRB | 1..1 |  | minLength=10; maxLength=34 | read — `Rachunek` (`Rachunek faktora`), grouped in 4s from the end, monospaced |
| `Faktura/Fa/Platnosc/RachunekBankowy/SWIFT` | SWIFT_Type | 0..1 |  | pattern=[A-Z]{6}[A-Z0-9]{2}([A-Z0-9]{3}){0,1} | read — `SWIFT` |
| `Faktura/Fa/Platnosc/RachunekBankowy/RachunekWlasnyBanku` | TRachunekWlasnyBanku | 0..1 |  |  | silent |
| `Faktura/Fa/Platnosc/RachunekBankowy/NazwaBanku` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `Bank` |
| `Faktura/Fa/Platnosc/RachunekBankowy/OpisRachunku` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `Opis rachunku` |
| `Faktura/Fa/Platnosc/RachunekBankowyFaktora/NrRB` | TNrRB | 1..1 |  | minLength=10; maxLength=34 | read — `Rachunek` (`Rachunek faktora`), grouped in 4s from the end, monospaced |
| `Faktura/Fa/Platnosc/RachunekBankowyFaktora/SWIFT` | SWIFT_Type | 0..1 |  | pattern=[A-Z]{6}[A-Z0-9]{2}([A-Z0-9]{3}){0,1} | read — `SWIFT` |
| `Faktura/Fa/Platnosc/RachunekBankowyFaktora/RachunekWlasnyBanku` | TRachunekWlasnyBanku | 0..1 |  |  | silent |
| `Faktura/Fa/Platnosc/RachunekBankowyFaktora/NazwaBanku` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `Bank` |
| `Faktura/Fa/Platnosc/RachunekBankowyFaktora/OpisRachunku` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `Opis rachunku` |
| `Faktura/Fa/Platnosc/Skonto/WarunkiSkonta` | TZnakowy | 1..1 |  | minLength=1; maxLength=256 | read |
| `Faktura/Fa/Platnosc/Skonto/WysokoscSkonta` | TZnakowy | 1..1 |  | minLength=1; maxLength=256 | read |
| `Faktura/Fa/WarunkiTransakcji/Umowy` | inline | 0..100 |  |  | read — `Umowa`, cap 50 |
| `Faktura/Fa/WarunkiTransakcji/Zamowienia` | inline | 0..100 |  |  | read — `Zamówienie`, cap 50 |
| `Faktura/Fa/WarunkiTransakcji/NrPartiiTowaru` | TZnakowy | 0..1000 |  | minLength=1; maxLength=256 | read — `Numery partii towaru` (joined, cap 50) |
| `Faktura/Fa/WarunkiTransakcji/WarunkiDostawy` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `Warunki dostawy` |
| `Faktura/Fa/WarunkiTransakcji/KursUmowny` | TIlosci | 1..1 | sequence[0..1] | totalDigits=22; fractionDigits=6; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,6})? | read — `Kurs umowny` = `<kurs> <waluta>` |
| `Faktura/Fa/WarunkiTransakcji/WalutaUmowna` | TKodWaluty | 1..1 | sequence[0..1] |  | read — with `KursUmowny` |
| `Faktura/Fa/WarunkiTransakcji/Transport` | inline | 0..20 |  |  | noticed |
| `Faktura/Fa/WarunkiTransakcji/PodmiotPosredniczacy` | TWybor1 | 0..1 |  |  | read — `Podmiot pośredniczący` = `tak` |
| `Faktura/Fa/WarunkiTransakcji/Umowy/DataUmowy` | TDataU | 0..1 | sequence[0..1] |  | read |
| `Faktura/Fa/WarunkiTransakcji/Umowy/NrUmowy` | TZnakowy | 0..1 | sequence[0..1] | minLength=1; maxLength=256 | read |
| `Faktura/Fa/WarunkiTransakcji/Zamowienia/DataZamowienia` | TDataU | 0..1 | sequence[0..1] |  | read |
| `Faktura/Fa/WarunkiTransakcji/Zamowienia/NrZamowienia` | TZnakowy | 0..1 | sequence[0..1] | minLength=1; maxLength=256 | read |
| `Faktura/Fa/Zamowienie/WartoscZamowienia` | TKwotowy | 1..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — `Wartość zamówienia` (total block) |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz` | inline | 1..10000 |  |  | read — lines |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/NrWierszaZam` | TNaturalny | 1..1 |  |  | read — `Lp.` |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/UU_IDZ` | TZnakowy50 | 0..1 |  | minLength=1; maxLength=50 | silent |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/P_7Z` | TZnakowy512 | 0..1 |  | minLength=1; maxLength=512 | read — `Nazwa` |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/IndeksZ` | TZnakowy50 | 0..1 |  | minLength=1; maxLength=50 | read — details |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/GTINZ` | TZnakowy20 | 0..1 |  | minLength=1; maxLength=20 | read — details |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/PKWiUZ` | TZnakowy50 | 0..1 |  | minLength=1; maxLength=50 | read — details |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/CNZ` | TZnakowy50 | 0..1 |  | minLength=1; maxLength=50 | read — details |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/PKOBZ` | TZnakowy50 | 0..1 |  | minLength=1; maxLength=50 | read — details |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/P_8AZ` | TZnakowy | 0..1 |  | minLength=1; maxLength=256 | read — `J.m.` |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/P_8BZ` | TIlosci | 0..1 |  | totalDigits=22; fractionDigits=6; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,6})? | read — `Ilość` |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/P_9AZ` | TKwotowy2 | 0..1 |  | totalDigits=22; fractionDigits=8; pattern=-?([1-9]\d{0,13}\|0)(\.\d{1,8})? | read — `Cena jedn. netto` |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/P_11NettoZ` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — `Wartość netto` |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/P_11VatZ` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — details `VAT <kwota>` |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/P_12Z` | TStawkaPodatku | 0..1 |  | minLength=1; maxLength=256 | read — `Stawka` (A.2) |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/P_12Z_XII` | TProcentowy | 0..1 |  | totalDigits=9; fractionDigits=6 | read — `Stawka` = `<n>% (OSS)` |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/P_12Z_Zal_15` | TWybor1 | 0..1 |  |  | read — details `zał. 15` |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/GTUZ` | TGTU | 0..1 |  | minLength=1; maxLength=256 | read — details |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/ProceduraZ` | TOznaczenieProceduryZ | 0..1 |  | minLength=1; maxLength=256 | read — details |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/KwotaAkcyzyZ` | TKwotowy | 0..1 |  | totalDigits=18; fractionDigits=2; pattern=-?([1-9]\d{0,15}\|0)(\.\d{1,2})? | read — details `akcyza <kwota>` |
| `Faktura/Fa/Zamowienie/ZamowienieWiersz/StanPrzedZ` | TWybor1 | 0..1 |  |  | read — row marked `przed korektą` |
| `Faktura/Stopka/Informacje` | inline | 0..3 | sequence[0..1] |  | read — cap 50 |
| `Faktura/Stopka/Rejestry` | inline | 0..100 | sequence[0..1] |  | read — `Rejestry`, cap 50 |
| `Faktura/Stopka/Informacje/StopkaFaktury` | TTekstowy | 0..1 | sequence[0..1] | minLength=1; maxLength=3500 | read — issuer box `Stopka`, paragraphs |
| `Faktura/Stopka/Rejestry/PelnaNazwa` | TZnakowy | 0..1 | sequence[0..1] | minLength=1; maxLength=256 | read — `Pełna nazwa` |
| `Faktura/Stopka/Rejestry/KRS` | TNrKRS | 0..1 | sequence[0..1] | pattern=\d{10} | read — `KRS` |
| `Faktura/Stopka/Rejestry/REGON` | TNrREGON | 0..1 | sequence[0..1] |  | read — `REGON` |
| `Faktura/Stopka/Rejestry/BDO` | inline token | 0..1 | sequence[0..1] | minLength=1; maxLength=9 | read — `BDO` |
| `Faktura/Podmiot1/Adres/KodKraju` | TKodKraju | 1..1 |  |  | read — in the address value, after the lines, when not `PL` |
| `Faktura/Podmiot1/Adres/AdresL1` | TZnakowy512 | 1..1 |  | minLength=1; maxLength=512 | read — address line 1 |
| `Faktura/Podmiot1/Adres/AdresL2` | TZnakowy512 | 0..1 |  | minLength=1; maxLength=512 | read — address line 2 |
| `Faktura/Podmiot1/Adres/GLN` | TGLN | 0..1 |  | minLength=1; maxLength=13 | silent |
| `Faktura/Podmiot1/AdresKoresp/KodKraju` | TKodKraju | 1..1 |  |  | read — in the address value, after the lines, when not `PL` |
| `Faktura/Podmiot1/AdresKoresp/AdresL1` | TZnakowy512 | 1..1 |  | minLength=1; maxLength=512 | read — address line 1 |
| `Faktura/Podmiot1/AdresKoresp/AdresL2` | TZnakowy512 | 0..1 |  | minLength=1; maxLength=512 | read — address line 2 |
| `Faktura/Podmiot1/AdresKoresp/GLN` | TGLN | 0..1 |  | minLength=1; maxLength=13 | silent |
| `Faktura/Podmiot1/DaneKontaktowe/Email` | TAdresEmail | 0..1 | sequence[0..1] | minLength=3; maxLength=255; pattern=(.)+@(.)+ | read — `E-mail` |
| `Faktura/Podmiot1/DaneKontaktowe/Telefon` | TNumerTelefonu | 0..1 | sequence[0..1] | minLength=1; maxLength=16 | read — `Telefon` |
| `Faktura/Podmiot2/Adres/KodKraju` | TKodKraju | 1..1 |  |  | read — in the address value, after the lines, when not `PL` |
| `Faktura/Podmiot2/Adres/AdresL1` | TZnakowy512 | 1..1 |  | minLength=1; maxLength=512 | read — address line 1 |
| `Faktura/Podmiot2/Adres/AdresL2` | TZnakowy512 | 0..1 |  | minLength=1; maxLength=512 | read — address line 2 |
| `Faktura/Podmiot2/Adres/GLN` | TGLN | 0..1 |  | minLength=1; maxLength=13 | silent |
| `Faktura/Podmiot2/AdresKoresp/KodKraju` | TKodKraju | 1..1 |  |  | read — in the address value, after the lines, when not `PL` |
| `Faktura/Podmiot2/AdresKoresp/AdresL1` | TZnakowy512 | 1..1 |  | minLength=1; maxLength=512 | read — address line 1 |
| `Faktura/Podmiot2/AdresKoresp/AdresL2` | TZnakowy512 | 0..1 |  | minLength=1; maxLength=512 | read — address line 2 |
| `Faktura/Podmiot2/AdresKoresp/GLN` | TGLN | 0..1 |  | minLength=1; maxLength=13 | silent |
| `Faktura/Podmiot2/DaneKontaktowe/Email` | TAdresEmail | 0..1 | sequence[0..1] | minLength=3; maxLength=255; pattern=(.)+@(.)+ | read — `E-mail` |
| `Faktura/Podmiot2/DaneKontaktowe/Telefon` | TNumerTelefonu | 0..1 | sequence[0..1] | minLength=1; maxLength=16 | read — `Telefon` |
| `Faktura/Podmiot3/Adres/KodKraju` | TKodKraju | 1..1 |  |  | read — in the address value, after the lines, when not `PL` |
| `Faktura/Podmiot3/Adres/AdresL1` | TZnakowy512 | 1..1 |  | minLength=1; maxLength=512 | read — address line 1 |
| `Faktura/Podmiot3/Adres/AdresL2` | TZnakowy512 | 0..1 |  | minLength=1; maxLength=512 | read — address line 2 |
| `Faktura/Podmiot3/Adres/GLN` | TGLN | 0..1 |  | minLength=1; maxLength=13 | silent |
| `Faktura/Podmiot3/AdresKoresp/KodKraju` | TKodKraju | 1..1 |  |  | read — in the address value, after the lines, when not `PL` |
| `Faktura/Podmiot3/AdresKoresp/AdresL1` | TZnakowy512 | 1..1 |  | minLength=1; maxLength=512 | read — address line 1 |
| `Faktura/Podmiot3/AdresKoresp/AdresL2` | TZnakowy512 | 0..1 |  | minLength=1; maxLength=512 | read — address line 2 |
| `Faktura/Podmiot3/AdresKoresp/GLN` | TGLN | 0..1 |  | minLength=1; maxLength=13 | silent |
| `Faktura/Podmiot3/DaneKontaktowe/Email` | TAdresEmail | 0..1 |  | minLength=3; maxLength=255; pattern=(.)+@(.)+ | read — `E-mail` |
| `Faktura/Podmiot3/DaneKontaktowe/Telefon` | TNumerTelefonu | 0..1 |  | minLength=1; maxLength=16 | read — `Telefon` |

### A.2 Enumerations and the labels shown

| Field | Value → meaning (`xsd:documentation`, abridged) → shown as |
|---|---|
| `Fa/RodzajFaktury` | `VAT` faktura podstawowa → `Faktura`; `KOR` faktura korygująca → `Faktura korygująca`; `ZAL` faktura dokumentująca otrzymanie zapłaty lub jej części przed dokonaniem czynności (art. 106b ust. 1 pkt 4) or under art. 106f ust. 4 → `Faktura zaliczkowa`; `ROZ` faktura wystawiona w związku z art. 106f ust. 3 → `Faktura rozliczeniowa`; `UPR` faktura z art. 106e ust. 5 pkt 3 → `Faktura uproszczona`; `KOR_ZAL` korygująca fakturę zaliczkową → `Faktura korygująca fakturę zaliczkową`; `KOR_ROZ` korygująca fakturę z art. 106f ust. 3 → `Faktura korygująca fakturę rozliczeniową` |
| `Platnosc/FormaPlatnosci` (also in `ZaplataCzesciowa`) | `1` Gotówka → `gotówka`; `2` Karta → `karta`; `3` Bon → `bon`; `4` Czek → `czek`; `5` Kredyt → `kredyt`; `6` Przelew → `przelew`; `7` Mobilna → `płatność mobilna`; other → raw |
| `Fa/TypKorekty` | `1` korekta skutkująca w dacie ujęcia faktury pierwotnej → `w dacie ujęcia faktury pierwotnej`; `2` w dacie wystawienia faktury korygującej → `w dacie wystawienia faktury korygującej`; `3` w dacie innej → `w innej dacie` |
| `Podmiot3/Rola` | `1` Faktor → `Faktor`; `2` Odbiorca (jednostki wewnętrzne, oddziały nabywcy) → `Odbiorca`; `3` Podmiot pierwotny (przejęty lub przekształcony) → `Podmiot pierwotny`; `4` Dodatkowy nabywca → `Dodatkowy nabywca`; `5` Wystawca faktury (w imieniu podatnika) → `Wystawca faktury`; `6` Dokonujący płatności → `Dokonujący płatności`; `7` JST – wystawca → `JST — wystawca`; `8` JST – odbiorca → `JST — odbiorca`; `9` Członek grupy VAT – wystawca → `Członek grupy VAT — wystawca`; `10` Członek grupy VAT – odbiorca → `Członek grupy VAT — odbiorca`; `11` Pracownik → `Pracownik`; `RolaInna`=1 + `OpisRoli` → the text |
| `Podmiot1/StatusInfoPodatnika` | `1` stan likwidacji → `w likwidacji`; `2` postępowanie restrukturyzacyjne → `w restrukturyzacji`; `3` stan upadłości → `w upadłości`; `4` przedsiębiorstwo w spadku → `przedsiębiorstwo w spadku` |
| `FaWiersz/P_12`, `ZamowienieWiersz/P_12Z` | `23` `22` `8` `7` `5` `4` `3` (no documentation) → `<n>%`; `0 KR` 0% krajowa (z wyłączeniem WDT i eksportu) → `0%`; `0 WDT` → `0% WDT`; `0 EX` eksport → `0% eksport`; `zw` zwolnione → `zw`; `oo` odwrotne obciążenie → `oo`; `np I` poza terytorium kraju (z wyłączeniem art. 100 ust. 1 pkt 4 i OSS) → `np I`; `np II` usługi z art. 100 ust. 1 pkt 4 → `np II`. Closed set (negative control kept outside the repo). |
| `FaWiersz/GTU` [0..1] | `GTU_01`…`GTU_13`, § 10 ust. 3 rozporządzenia JPK → the code as written |
| `FaWiersz/Procedura` | `WSTO_EE`, `IED`, `TT_D`, `I_42`, `I_63`, `B_SPV`, `B_SPV_DOSTAWA`, `B_MPV_PROWIZJA` (§ 10 ust. 4) → the code as written |
| `Platnosc/ZnacznikZaplatyCzesciowej` | `1` zapłacono w części → `w części`; `2` zapłacono w całości w dwóch lub więcej częściach → `w całości, w częściach` |
| `Adnotacje/P_16` (TWybor1_2) | `1` metoda kasowa (art. 19a ust. 5 pkt 1 / art. 21 ust. 1) → flag `metoda kasowa`; `2` → none |
| `Adnotacje/P_17` | `1` samofakturowanie (art. 106d ust. 1) → `samofakturowanie` |
| `Adnotacje/P_18` | `1` odwrotne obciążenie → `odwrotne obciążenie` |
| `Adnotacje/P_18A` | `1` mechanizm podzielonej płatności (> 15 000 zł, zał. 15) → `mechanizm podzielonej płatności` |
| `Adnotacje/Zwolnienie` | choice: `P_19`=1 (dostawa zwolniona: art. 43 ust. 1, art. 113 ust. 1 i 9, art. 82 ust. 3 lub inne) + one of `P_19A` (przepis ustawy) / `P_19B` (przepis dyrektywy 2006/112/WE) / `P_19C` (inna podstawa prawna) → flag `zwolnienie z VAT` + issuer field `Podstawa zwolnienia (przepis ustawy)`, `(dyrektywa)` or `(inna)`; or `P_19N`=1 → silent |
| `Adnotacje/NoweSrodkiTransportu` | choice: `P_22`=1 (WDT nowych środków transportu) + `P_42_5` (`1` obowiązek z art. 42 ust. 5, `2` nie) + `NowySrodekTransportu` [1..10000] → flag `wewnątrzwspólnotowa dostawa nowych środków transportu`, flag `obowiązek z art. 42 ust. 5 ustawy` when `P_42_5`=1, vehicles noticed; or `P_22N`=1 → silent |
| `Adnotacje/P_23` | `1` procedura uproszczona, drugi w kolejności podatnik (art. 135 ust. 1 pkt 4 lit. b i c, ust. 2) → `procedura uproszczona trójstronna` |
| `Adnotacje/PMarzy` | choice: `P_PMarzy`=1 (procedury marży art. 119 lub 120) + one of `P_PMarzy_2` (biura podróży, art. 119 ust. 1) → `procedura marży dla biur podróży`; `P_PMarzy_3_1` (towary używane, art. 120) → `procedura marży — towary używane`; `P_PMarzy_3_2` (dzieła sztuki) → `procedura marży — dzieła sztuki`; `P_PMarzy_3_3` (przedmioty kolekcjonerskie i antyki) → `procedura marży — przedmioty kolekcjonerskie i antyki`; none of the four → `procedura marży`; or `P_PMarzyN`=1 → silent |
| `Fa/FP` | `1` faktura z art. 109 ust. 3d (do paragonu) → `faktura do paragonu` |
| `Fa/TP` | `1` istniejące powiązania między nabywcą a dostawcą (§ 10 ust. 4 pkt 3) → `powiązania między nabywcą a dostawcą` |
| `P_13_x` / `P_14_x` pairs | `P_13_1`+`P_14_1`+`P_14_1W` stawka podstawowa 23% albo 22%; `_2` obniżona pierwsza 8% albo 7%; `_3` obniżona druga 5%; `_4` ryczałt dla taksówek osobowych; `_5`+`P_14_5` (no W) procedura szczególna dział XII rozdz. 6a (OSS); `P_13_6_1` 0% z wyłączeniem WDT i eksportu; `P_13_6_2` 0% WDT; `P_13_6_3` 0% eksport; `P_13_7` zwolnione; `P_13_8` poza terytorium kraju (z wyłączeniem `_5` i `_9`); `P_13_9` usługi art. 100 ust. 1 pkt 4; `P_13_10` odwrotne obciążenie art. 17 ust. 1 pkt 7 i 8 oraz inne krajowe; `P_13_11` procedura marży art. 119 i 120. `P_13_6_1`…`P_13_11` have no `P_14`. For advance invoices the values are the advance; for corrections the difference. Labels in 7.5. |
| `Fa/P_15` | należność ogółem; ZAL: kwota zapłaty; ROZ (art. 106f ust. 3): kwota pozostała do zapłaty; KOR: korekta kwoty → labels in 7.5 |
| `Platnosc/Zaplacono` | choice[0..1]: `Zaplacono`=1 + `DataZaplaty` → `Zapłacono` `tak, <data>`; or `ZnacznikZaplatyCzesciowej` + `ZaplataCzesciowa` [1..100] |
| `Podmiot1/PrefiksPodatnika` | the 28 EU codes incl. `EL` (Grecja) and `XI` (Irlandia Północna) → prefix of `NIP` |
| `Podmiot2/JST`, `GV` | `1`/`2` → silent |
| `RachunekBankowy/RachunekWlasnyBanku` | `1`/`2`/`3` → silent |

### A.3 Caps that bound the reader

| Element | Schema | Viewer |
|---|---|---|
| `Podmiot3` | [0..100] | 50 shown + notice |
| `DaneKontaktowe` | [0..3] per party | all |
| `WZ` | [0..1000] | 50 + notice |
| `DaneFaKorygowanej` | [1..50000] within its optional group | 50 + notice |
| `Podmiot2K` | [0..101] | noticed |
| `ZaliczkaCzesciowa` | [0..31] | noticed |
| `DodatkowyOpis` | [0..10000] | 50 + notice |
| `FakturaZaliczkowa` | [0..100] | 50 + notice |
| `FaWiersz` | [0..10000] | parser cap 10 000 (all shown) |
| `Rozliczenie/Obciazenia`, `Odliczenia` | [0..100] each | 50 + notice |
| `ZaplataCzesciowa` | [1..100] | 50 + notice |
| `TerminPlatnosci` | [0..100] | 50 + notice |
| `RachunekBankowy` | [0..100] | 50 + notice |
| `RachunekBankowyFaktora` | [0..20] | all |
| `Umowy`, `Zamowienia` | [0..100] each | 50 + notice |
| `NrPartiiTowaru` | [0..1000] | 50 + notice |
| `Transport` | [0..20] | noticed |
| `ZamowienieWiersz` | [1..10000] | parser cap 10 000 |
| `Stopka/Informacje` | [0..3] | all |
| `StopkaFaktury` | ≤ 3500 characters | `displayParagraphs` limit 3500, 50 paragraphs |
| `Rejestry` | [0..100] | 50 + notice |
| `Zalacznik/BlokDanych` | [1..1000] | own notice |
| Text fields | `TZnakowy` ≤ 256, `TZnakowy512` ≤ 512, `TZnakowy50` ≤ 50, `Telefon` ≤ 16, `IDNabywcy` ≤ 32, `BDO` ≤ 9, `IPKSeF` = 13, `NrRB` 10–34 | display limits in 7.5 (never below the schema maximum for a field shown) |
| Amounts | `TKwotowy` 18 digits, 2 decimals; `TKwotowy2` 22 digits, 8 decimals; `TIlosci` 22 digits, 6 decimals | `formatDecimal` accepts up to 22 integer and 8 fraction digits |

## 15. Changed from the draft and why

**Schema facts (the draft's † items that turned out different).**
1. `P_14_5` has no `W` variant, and `P_13_6_1`…`P_13_11` have no `P_14`. Those VAT rows have one column.
2. `P_10` is a discount **amount** (`TKwotowy2`), not a percentage.
3. `KursWalutyZ` is the rate for advance-payment invoices (art. 106b ust. 1 pkt 4), shown in the total block. The general rate is the per-line `KursWaluty` (line details). `KursUmowny`/`WalutaUmowna` are separate, in the transaction terms.
4. `PrzyczynaKorekty` and `TypKorekty` are direct children of `Fa`. `TypKorekty` is labelled `Skutek korekty`, with the date-of-effect meanings (A.2).
5. `P_15` means a different amount by kind, so the total's label follows the kind: `Kwota korekty`, `Kwota zapłaty`, `Kwota pozostała do zapłaty`.
6. VAT row labels follow the schema: `_4` `ryczałt dla taksówek`, `_8` `poza krajem`, `_11` `procedura marży`, the three 0% rows.
7. `P_12` is a closed enumeration, and `0 KR`, `0 WDT`, `0 EX` are shown as `0%`, `0% WDT`, `0% eksport`.
8. `GTU` is [0..1] per line. `Procedura`, `PKOB`, `P_11Vat`, `P_6A`, `P_12_XII`, `P_12_Zal_15`, `KwotaAkcyzy` and `StanPrzed` are now read.
9. Parties missing from the draft:
   - `IDWew`, `Udzial`, `StatusInfoPodatnika`, `AdresKoresp`, `NrEORI` and `PrefiksPodatnika` are read;
   - `PodmiotUpowazniony` is noticed.
10. `WarunkiTransakcji` is [0..1], with repeatable `Umowy`/`Zamowienia`. It gets its own section rather than the issuer box, because its values are structured.
11. `Stopka/Informacje` is [0..3], with `StopkaFaktury` ≤ 3500 characters and multi-line. The paragraph limit is 3500, so a valid footer is never cut (the draft's 1000 would cut one).
12. `LinkDoPlatnosci` must contain `IPKSeF=`. `IPKSeF` is read, as plain text.
13. FA(3) blocks the draft did not list:
    - `Rozliczenie` (read: the sums in the total, the reasons in the issuer box);
    - `ZaplataCzesciowa`, `RachunekBankowyFaktora` and `Skonto` (read);
    - `Zalacznik` (its own notice).
14. `FakturaZaliczkowa` is a choice: a KSeF number, or `NrKSeFZN` plus a number.
15. `DaneFaKorygowanej/NrKSeFN` marks a corrected invoice from outside KSeF (`faktura spoza KSeF`).

**Design changes.**
16. Two PRs (orchestrator). C1 contains no PDF code. `InvoiceBlock`, `invoiceBlocks` and `paginate` move to C2, because only pagination needs them.
17. Only FA(3) is verified. Any other `Faktura` version gets the "other version" notice; the draft's FA(2) dispatch, FA(2) fixture and PEF fixture are cut. The notice text changed from `Nieznana wersja…` to `Inna wersja…`, because FA(2) is known, just not verified.
18. `InvoiceRef` carries the caller's link (`knownViewUrl`). A pending sale or a missing index entry still offers **Otwórz w KSeF**, so the draft's ledger lookup and its third message are cut.
19. The display model is `head`/`tail` sections of fields instead of eleven named arrays. The screen needs one section view, and the tests compare plain lists.
20. Money: one string-based `formatDecimal` for every number. The draft's `Double` path through `formatAmount` is cut; a test pins that the results are equal.
21. The element cap is 200 000 (was 100 000), so a valid 10 000-line invoice is not refused.
22. The unknown-element rule is a complete classification (A.1, script-checked): read, silent and noticed.
23. `ZamowienieWiersz` has its own mapping (`P_7Z`, `P_8BZ`, `P_9AZ`, `P_11NettoZ`, `P_11VatZ`, `P_12Z`).
24. The isolation rule is stated precisely ("exactly one issuer part → as is").
25. P16 rule (7.9):
    - the rewind is persisted at once, instead of living in memory, because otherwise a run that fails first could lose the recovery;
    - re-downloads are classified by `recoverUntil` and announced as one summary line per run;
    - the case table states the residuals.
26. `MenuModel.Row.ksefNumber` is non-optional, because the snapshot's is. The draft's fallback branch is dead and cut.
27. The source check is a `KsefCoreTests` test, because `build-app.sh` has no import-check step to extend.
28. The notification numbers come through a defaulted `RunOptions.notifyInvoices`, so the many existing `notify` call sites and the run test rig stay untouched.
29. The dark-mode PDF test sets `.colorScheme` on the input instead of `NSApp.appearance`, because tests never touch `NSApp`.
30. The draft's probe send of `fa3-full.xml` on TEST is cut: static NIPs cannot be used with random-NIP identities, and xmllint validated the fixture.
31. Address lines are separate fields. That removes the need for isolates in addresses.

**Cut for simplicity, without loss.**
- The ledger lookup for sales.
- The `file`-differs log line: the field is simply never read.
- The `Nieznana`/FA(2) distinction.
- `blocks` in C1.
- `Schemat`'s version suffix.
- Zero-valued VAT rows are shown when present: no special case.

## 16. Amendments from the C1 reviews (2026-12-17)

The security review, the code review and the second-opinion review of PR C1 changed these points. Where this section and an earlier one disagree, this section holds.

- **Hash line (7.1 step 6, 7.5).** The SHA-256 is compared with the hash recorded in `index.jsonl` in the same folder, so the texts claim only that. `Zgodność` = `plik zgodny ze skrótem zapisanym przy pobraniu (SHA-256)`. The failure text is `Plik faktury ma inny skrót SHA-256 niż zapisany przy pobraniu — podgląd wyłączony.` A process that rewrites both the XML and its index line is not detected: an accepted limit (the README says so); a hash list outside the invoice folder is a possible follow-up.
- **Bytes (7.3).** Bytes containing 0x00 are refused as an encoding failure before the DOCTYPE scan. Without this, ASCII-only UTF-16 without a BOM is valid UTF-8, hides `<!DOCTYPE` from the byte scan and is auto-detected by `XMLParser`. `String(validating:as:)` needs macOS 15, so the UTF-8 check is `String(data:encoding:)`.
- **Open flags (7.1).** `O_NONBLOCK` is added, so a FIFO or a device at the derived path is refused as not a regular file and never blocks.
- **App-owned text never carries issuer text that is not plain (7.4, 7.5).** An unknown element name is listed in the not-shown notice only when it matches `^[A-Za-z0-9_]{1,40}$`; any other is shown once as `nieznany element`. A `kodSystemowy` is shown only when it matches `^[A-Za-z0-9 ()_.-]{1,20}$`; otherwise the notice says `nieznana` and `Schemat` says `nieznany`. The VAT table title carries the currency only when it is `^[A-Z]{3}$`; otherwise it is `Podsumowanie VAT`. The title is a model field (`InvoiceDocument.vatTitle`).
- **Not-shown names** are collected with a set and collection stops at 11 names, so many distinct unknown elements cost linear time.
- **Test double.** `FakeKsef` ignores the queried date range, so `RunTests.testUnannouncedNewInvoicesSurviveAShrinkDetectedInTheSameRun` shows a middle invoice as downloaded again; real KSeF would not return it. The test is about which carried entries are new; its asserted `Ponownie pobrane: 1` and `recovered=1` come from the fake and would be 0 on real KSeF.
- **Date-times (7.6).** A value without a time zone is valid `xsd:dateTime`; it is shown as written, as `DD.MM.YYYY HH:MM`, without the invalid-value notice. Values with `Z` or an offset are converted to Warsaw time as before. A plain date or a zoneless date-time must be a real calendar date (`2026-02-31` is shown raw with the invalid-value notice); a zoned value with an impossible day still rolls over in the shared time parser, an accepted limit.
- **`displayText` (shared).** At most four combining marks are kept per character, and a run of blank characters becomes its first character. This applies to every caller (menu, widget, summary, viewer).
- **Folder failure text** goes through `displayText` with a limit of 300.
- **Body layout (7.8).** The body is a plain `VStack(spacing: 12)` inside the `ScrollView`; only the line rows sit in a `LazyVStack`. One lazy stack around everything did not draw the tail sections in the offscreen renders. PR C2's block refactor keeps this shape.
- **Window with no settings.** The viewer shows the folder failure with the not-configured text instead of doing nothing. `InvoiceFailure.folderURL` is optional and nil here, so `Otwórz folder faktur` is not offered (the action needs settings).
- **`.date` failures** carry the re-checked `knownViewUrl`, never a link built from a date that failed validation. An index that cannot be loaded is the `unreadable` kind with the loader's message.
- **Index recovery (7.9).**
  - Entries after the announce mark whose storage date is at or before `recoverUntil` are recovered, not new, also when they were appended by a run that died before announcing them. The carried entries are split with the `recoverUntil` the store held when it opened, before this run's rewind: in the run that detects a shrink with no recovery open, every carried entry is therefore new and is announced, unless the run that detects the shrink ends without announcing them before its checkpoint passes `recoverUntil` (it dies, or it fails or stops early and can write neither the report nor the notification): the next run then finds the recovery open and counts them in `Ponownie pobrane` (an accepted limit: it needs an index loss with unannounced invoices and, in that same run, a crash or an unwritable report together with an undelivered notification; closing it would take one more persisted key). Only an entry whose line slid to or below the announce mark is not announced (case F stays a residual).
  - A run that detected the shrink is never a quiet quit: it always sends the recovery notification.
  - `indexEntries` and `recoverUntil` are decoded leniently: a wrong-typed or unparseable value is treated as missing. A `recoverUntil` later than now is dropped when the store opens (log `state recoverUntil in the future: ignored`).
  - The detection report note gains a second sentence: `Faktury usunięte ze środka pliku nie zostaną pobrane ponownie — pełne ponowne pobranie: usuń razem pliki state.json i index.jsonl.`
  - Residuals, stated in the README: on a day with a recovery the widget's `nowe dziś` count and the newest rows include the re-downloaded invoices; the 60-per-hour cap counts the surviving `savedAt` values, so in the hour of a loss a recovery run can ask for more and is then ended as partial by KSeF's own limit.
  - The entries beyond the announce mark are read before the rewind, so a rewind that cannot write `state.json` fails the run with those invoices still listed and announced (`RunTests.testAFailedRewindStillAnnouncesInvoicesSavedEarlier`).
- **Accepted, not changed.** A symlinked directory inside the invoice folder is followed (only the last component is checked; the content must still match the recorded hash). A line name or an invoice number that imitates a total is shown where the invoice has it: inherent to showing an invoice. An unparseable `P_15` is shown raw in the total row with the invalid-value notice.

## 17. Amendments from PR C2 (2026-12-17)

What PR C2 built differs from 7.10 and 7.11 in these points. Where this section and an earlier one disagree, this section holds.

- **Text extraction (5.4, 6, 7.11 step 4).** The spike passed (`InvoicePDFTests.testImageRendererPdfTextIsExtractable`), so the PDFKit fallback was not built. Quartz adds only `Producer`, `CreationDate` and `ModDate`; `testQuartzDocumentAttributes` and `testPdfCarriesNoInvoiceMetadata` allow those and fail on any other key. The producer string names the macOS version: accepted.
- **Scaled layout (replaces "Fonts: 9 pt body, 8 pt captions, 14 pt title" in 7.11).** The page views are laid out at the width a 9 pt body needs (`InvoicePDF.layoutWidth`, 756 pt) and drawn scaled by 9/13 (`InvoicePDF.scale`), so the screen's views and column widths are reused unchanged. Captions and the title keep the screen's ratio. The footer is outside the scaled content and is a real 7 pt.
- **Block gaps follow the screen.** The space between blocks belongs to the block above it: 6 pt below a lines header, 4 pt between two lines (or two order lines, or two issuer fields), 8 pt between the issuer caption and its first field, 12 pt elsewhere. The heights passed to `paginate` include the gap and are scaled.
- **Issuer text.** The boxed section of the screen cannot be drawn across a page break, so in the PDF the issuer caption and each issuer field carry a dashed rule on their left edge instead of a frame.
- **`.total` only when there is a total.** `invoiceBlocks` emits the `.total` block only when `document.total` is not empty (`InvoiceBlocksTests.testBlocksFollowTheDocumentOrder`).
- **File name.** `pdfFileName` needs no shortening step: `Faktura `, an 11-character date with its space, at most 60 characters of `<numer>` and `.pdf` make at most 83 characters by construction, inside the 100 of 7.11 (`InvoiceBlocksTests.testPdfFileName`).
- **Page count at the cap.** 500 lines paginate to 13 pages and 10 000 lines to 371 when measured, on the development Mac and on the CI runner (both macOS 27.0.1); `InvoicePDFTests.testLongInvoicesPaginate` asserts that the PDF has as many pages as the computed layout and that the count lies in a range (11 to 16 pages for 500 lines, 300 to 450 for 10 000), not the exact numbers, because the heights come from system text measurement. The count is not the 197 of the plan: 197 is the result of `InvoiceBlocksTests.testTenThousandLinesPaginate` with the synthetic 14 pt rows that test uses, which pins `paginate`, not the real heights. Making the PDF runs on the main thread, and the window does not respond meanwhile: an accepted limit (the times are in the measured costs below).
- **While a PDF is made.** The document stays on screen, the buttons beside the label are disabled, and the label `Przygotowywanie PDF…` stands next to them (`InvoiceRenderTests.testRenderToolbarWhilePreparingThePdf`). A second request while one is being made does nothing.
- **Alert texts.** `Nie można zapisać PDF` (with the system's reason) and `Nie można przygotować PDF: część faktury nie mieści się na stronie.` are pinned (`InvoicePDFTests.testTheAlertTextsArePinned`). The text `Nie można wydrukować PDF`, shown when the system cannot make a print job from the PDF, is not pinned by a test.
- **Notification numbers (7.11).** The new-invoice, partial and recovery notifications carry the numbers of new invoices only, at most 50; recovered invoices are never among them. The failure notification carries none, also when its text says `Zapisano wcześniej: n.` (`RunTests.testAFailureAfterSavingCarriesNoNumbersEither`): a failed run that saved invoices earlier gives no click path to them. A click validates every number again (`InvoiceLocateTests.testInvoiceRefsFromUserInfoKeepOnlyValidNumbers`).
- **Stepper.** `InvoiceStepper` lives in `widget/App/InvoiceStepper.swift` (`InvoiceStepperTests`) and is held by the window's view state; it is shown when there are two or more invoices and does not wrap.
- **Parser (7.3, 7.13).** The statement that the parser "aborts on any DTD callback" is too strong: the byte check refuses a DOCTYPE, and the parser alone reports no callback for an external entity declaration and returns empty text without reading anything (`InvoiceXmlTests.testTheParserNeverReadsAnExternalEntity`).

- **Over-tall blocks (overrides 7.10).** 7.10's "The caps make this unreachable, and a test proves it at the caps" is wrong. For the PDF every section is a caption block plus one block per field row (`invoiceBlocks(_:splitSections:)`; the screen keeps its blocks), so a section breaks between rows, and its caption, for the issuer part the heading and the unchecked-text caption, is registered as a header: `paginate` puts it at the top of every continuation page and never ends a page with it (`InvoiceBlocksTests.testPaginate`). On real documents `InvoicePDFTests.testThirtyCorrectedInvoicesBreakBetweenRowsAndRepeatTheCaption` checks the caption on page 2 only, `testTheIssuerCaptionRepeatsOnEveryPageOfThatPart` that the heading and the caption are present on every page of that part (not their position), and `testTwentyBankAccountsAndFifteenRegistersFit` that the pages fit. The fields of one group may be split across pages. A single row taller than a page still makes the export fail with the pinned text and nothing is truncated (`testASingleRowTallerThanAPageStillFails`).
- **Width check.** Blocks are measured at the layout width, and a block that reports a larger width, for example the fixed-size VAT table with out-of-schema amounts, fails the export with the same text instead of running off the sheet (`testABlockWiderThanThePageFailsInsteadOfBeingCutOff`). The widest in-schema VAT table (13 rows of 16-digit amounts) fits for positive amounts: 516,5 pt of the 523,28 pt text box, 6,8 pt from the right margin (`testTheWidestBlocksStillFit`). With negative amounts (the amount type allows a minus sign) it measures 528,9 pt, wider than the page, and the export fails visibly with the same text (`testThirteenNegativeSixteenDigitVatRowsAreWiderThanThePageAndFailVisibly`).
- **Temp files (overrides the row in 7.13).** The row describes the directory-listing test of the plan. `InvoicePDFTests.testMakingAPdfWritesNoFiles` now pins that the source of `InvoicePDF.swift` uses no file API and that the bytes start with `%PDF-`. A review measured zero bytes written around a 429-page `make`; that is a measurement, not a test.
- **Raw structure.** `InvoicePDFTests.testTheRawPdfHasNoActiveContent` opens a PDF made with a view URL with `CGPDFDocument` and holds the catalog keys to `Pages, Type, Version`, the page keys to `Contents, Parent, Resources, Type, MediaBox` and the info keys to `CreationDate, ModDate, Producer`; the raw bytes hold no `/URI`, `/JS`, `/JavaScript`, `/Launch`, `/EmbeddedFile`, `/AcroForm`, `/OpenAction`, `/Annots` or `/ObjStm`.
- **Pending clicks.** The click handler is set at every launch, so a click after a first setup works; the delegate is still installed only when the app is configured. A click that arrives before the window presenter exists is kept (`PendingInvoiceRefs`, `PendingInvoiceRefsTests`), logged as `notification click before the window exists: kept`, and shown right after the presenter is assigned; a later click replaces a kept one.
- **Notification numbers, again.** `invoiceRefs(fromUserInfo:)` keeps the first occurrence of each number and stops reading after the first 50 distinct valid ones (`InvoiceLocateTests.testInvoiceRefsFromUserInfoCollapseDuplicatesKeepingTheFirstOccurrence`, `testInvoiceRefsFromUserInfoStopAfterTheFirstFiftyDistinctNumbers`).
- **File name (extends the file name bullet).** The "83 characters by construction" bound holds in characters only; the name is also cut so that it is at most 200 UTF-8 bytes, at a character boundary, and the KSeF number used for an empty invoice number goes through the same filter (`InvoiceBlocksTests.testPdfFileNameIsBoundedInBytesAtACharacterBoundary`, `testPdfFileNameFallbackIsFilteredLikeTheNumber`). The filter decides per Unicode scalar, not per character, so that a letter which joins the next scalar into one character cannot carry a separator through: alphabetic scalars and decimal digits are kept, as are the space and `- _ . , ( )`; a combining mark is kept only after a kept letter or digit, at most four per letter or digit, however many format scalars split the runs; format characters (joiners, bidi controls, tags, `U+0600` to `U+0605`) are removed, controls and line and paragraph separators become a space, and everything else, path separators, other punctuation and symbols and other spaces, becomes `-` (`testPdfFileNameFilterWorksScalarByScalar`, `testPdfFileNameKeepsAtMostFourMarksPerLetterWhenFormatScalarsSplitTheRuns`, `testPdfFileNameOfPseudoRandomTextHasNoSeparatorControlOrBidiScalar`). The room for the number is 177 bytes with a valid date and 188 without one.
- **Measured costs (replaces "10 to 11 s").** About 0.5 s for 500 lines and about 10 s for 10 000 short lines are the development Mac's figures; the CI runner is slower and varies between runs, roughly 1.5 to 3 s and 35 to 55 s. An invoice at the reader's caps (10 000 lines plus 10 000 order lines, or long names) measured 22 to 27 s, a PDF of 60 to 100 MiB and a peak memory use above 1 GB. These are review measurements, not test assertions; `testLongInvoicesPaginate` prints its own times and asserts page counts, not seconds. The job title `Faktura <numer KSeF>` appears in the system print queue.
