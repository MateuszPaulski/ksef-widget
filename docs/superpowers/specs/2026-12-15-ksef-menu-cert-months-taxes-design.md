# KSeF menu parity, certificate expiry, month breakdown and tax estimates — design

Date: 2026-12-15
Status: scope chosen by the owner; technical calls by the orchestrator (O), details by the spec author (S)

## 1. Intent

The owner picked items from a list of extension ideas. This design covers four of them, shipped as two pull requests in this order:

- **PR A** — (12) the menu-bar menu shows what the widget shows ("we can show similar data there in case the widget is not used"), and (9) a reminder before the KSeF certificate expires.
- **PR B** — (4) a month-by-month breakdown with the largest suppliers and clients, and (3) a VAT and ryczałt estimate.

The owner is a Polish sole proprietor (JDG) on ryczałt and an active VAT payer, and uses the app daily against production KSeF. Items (1), a readable invoice view with PDF, and (13), a signed downloadable package with auto-update and multi-NIP support, come later and are not designed here. Nothing below may block them (7.12).

## 2. Goals

1. The app is fully usable without the widget. The menu shows the year summary line and the latest invoices, each opening the same KSeF link as the widget row. The data comes from the same snapshot, through the same rules.
2. The owner learns about an expiring certificate well before fetching stops:
   - one notification each at 30, 7 and 1 days left, each sent once and remembered across restarts;
   - a visible state from 30 days down in the menu, the settings window and the widget;
   - after expiry, a failure that names the cause in Polish.
3. A **Podsumowanie** window shows, for the current year (and the previous one when the ledger covers it):
   - a month table of net expenses, net incomes, input VAT, output VAT and their difference;
   - the largest suppliers and clients by net amount;
   - for the current and the previous VAT period, an estimated VAT to pay and an estimated ryczałt, clearly labelled as estimates.
4. Every Swift suite stays green after each commit. Both PRs pass `.github/workflows/ci.yml`.

## 3. Non-goals

- Item 1 (invoice view, PDF) and item 13 (distribution, auto-update, multi-NIP).
- No currency conversion. No exchange rates. No health-insurance (składka zdrowotna) or income thresholds. No ZUS. No tax deadlines or tax advice in the UI.
- No estimate line in the menu or the widget (7.11).
- No new settings in PR A. PR B adds exactly two: the VAT period and the ryczałt rate.
- No change to `index.jsonl`, `state.json`, `invoices/`, `reports/`, `identity.json` or their formats.
- No edit of the historical specs and plans in `docs/superpowers/`, nor of the text of ADR-0001…0013. Only the status line and index row of ADR-0013 change (7.8).
- No change to the widget extension's entitlements, the snapshot path, the probe or the run schedule.

## 4. Anti-goals

- **Silent failure.** An unreadable snapshot or ledger says so where its data would be. A summary or estimate covering only part of a period never looks complete.
- **Breaking the fetch.** Nothing new may:
  - make a run fail that would have succeeded;
  - delay the new-invoice notification;
  - run during **Sprawdź połączenie** (except naming the expiry cause in its failure, 7.4).
- **Markup from invoice data.** Seller, buyer and counterparty names are attacker-controlled: anyone can invoice this NIP. They are never interpreted as markup, never allowed to reorder neighbouring text, and links still go through the allow-list.
- **Misreading old files.** Snapshots, ledgers and settings written by the installed version are read correctly, and the installed widget keeps working with a newer snapshot. The frozen fixtures stay frozen.
- **Tax advice.** Every figure in PR B is labelled an estimate, and the UI says why.
- **Money in binary floating point.** Sums stay in integer grosze (ADR-0013).

## 5. Constraints and recon facts

Sources (fetched 2026-12-15):

- "OpenAPI": the TEST OpenAPI, `https://api-test.ksef.mf.gov.pl/docs/v2/openapi.json`, API 2.11.0.
- "docs": the official docs repository `CIRFMF/ksef-api`, default branch.
- "podatki.gov.pl": the Ministry's guidance pages, listed in 5.4.
- "spec 2026-11-27": the earlier design in this repo, for facts observed on TEST.

### 5.1 Metadata: counterparties and amounts

- `InvoiceMetadata.seller` (required) is `{nip (required), name (nullable, ≤ 512)}` (OpenAPI `InvoiceMetadataSeller`).
- `InvoiceMetadata.buyer` (required) is `{identifier (required): {type (required), value (nullable, ≤ 50)}, name (nullable, ≤ 512)}` (OpenAPI `InvoiceMetadataBuyer`, `InvoiceMetadataBuyerIdentifier`).
  - `type` is one of `Nip` ("10 cyfrowy numer NIP"), `VatUe` ("Identyfikator VAT UE podmiotu unijnego"), `Other` ("Inny identyfikator") and `None` ("Brak identyfikatora nabywcy") (`BuyerIdentifierType`).
  - The changelog of the API version that introduced it replaced the pair `identifier` + `identifierType` with this object.
  - **UNCONFIRMED:** whether a `VatUe` value carries the country prefix (FA(3) has `KodUE` and `NrVatUE` as separate elements), and whether `value` is null or absent for `None`. The ledger stores both verbatim, so neither matters for correctness. The PR B TEST probe prints them (plan B, Task 7).
- For purchases (`Subject2`) the counterparty is the seller. For sales (`Subject1`) it is the buyer.
- `vatAmount` is "Łączna kwota VAT wyrażona w PLN". `netAmount` and `grossAmount` carry no currency note ("Łączna kwota netto/brutto") (OpenAPI).
  - Observed on TEST 2026-11-27 (spec 2026-11-27, 5.3): a EUR `Vat` invoice came back with net and gross in EUR and `vatAmount` 98.42, its `P_14_1W`. So `vatAmount` is in PLN for every invoice.
  - The docs repository says nothing more about how either amount is derived (searched for `vatAmount`, `netAmount`, "kwota VAT").
  - **UNCONFIRMED:** what `vatAmount` holds for a foreign-currency invoice whose issuer omitted `P_14_xW`.
- Corrections:
  - observed on TEST 2026-11-27, `Kor` only: net, gross and VAT all arrive with the invoice's sign;
  - **UNCONFIRMED** for `KorZal`, `KorRoz`, `KorPef` and `KorVatRr`.
- **UNCONFIRMED** (spec 2026-11-27, 5.2):
  - `Zal` + `Roz` may count a sale twice, depending on the issuer;
  - `Upr` may lack a net amount;
  - what `vatAmount` means for `VatRr`/`KorVatRr` (FA_RR, the farmer's flat-rate refund) and for PEF invoices is not documented.

### 5.2 Certificate expiry

- The certificate lists in the KSeF API carry `validFrom` and `validTo`, and statuses include `Expired`: "Certyfikat wygasł i nie może zostać użyty do uwierzytelnienia" (OpenAPI `CertificateListItem`). The app does not call those endpoints. It reads `notAfter` from the certificate file it stores, which is authoritative and needs no network.
- The orchestrator states that a KSeF certificate is valid for up to two years. The design does not depend on that.
- What KSeF answers for an expired certificate is **UNCONFIRMED**. There are two candidates:
  - the status poll (`GET /auth/{referenceNumber}`) can end with code 460, "Uwierzytelnianie zakończone niepowodzeniem z powodu błędu certyfikatu", with one of these details: "Nieważny certyfikat", "Błąd weryfikacji łańcucha certyfikatów", "Niezaufany łańcuch certyfikatów", "Certyfikat odwołany", "Certyfikat zawieszony", "Niepoprawny certyfikat" (OpenAPI, `AuthenticationOperationStatusResponse`);
  - `POST /auth/xades-signature` can reject synchronously with 400 and exception code 21115, "Nieprawidłowy certyfikat." (OpenAPI).
- Today's run therefore reports either `Uwierzytelnienie w KSeF nieudane (kod 460: Uwierzytelnianie zakończone niepowodzeniem z powodu błędu certyfikatu — Nieważny certyfikat.)` or the formatted 400 error. Neither says "wygasł".
- An expired certificate cannot be made with `/usr/bin/openssl`. LibreSSL 3.3.6 refuses `-days 0` and negative days ("too small") and falls back to 30. So there is no TEST probe of KSeF's answer.
- The frozen fixture certificates in `widget/CoreTests/Fixtures/xades-*.json` have `notAfter` 2026-12-26T18:29:26Z (UTCTime). After that date they are expired, so no code may check them against the wall clock.
- A 9000-day certificate from `/usr/bin/openssl` ends in 2051, so its `notAfter` is a GeneralizedTime.
- `Certificate` (`widget/Core/Certificate.swift`) parses the DER by hand up to the issuer. The validity `SEQUENCE {notBefore, notAfter}` follows the issuer (RFC 5280). `notAfter` is a `UTCTime` (`YYMMDDHHMMSSZ`, YY ≥ 50 → 19YY, else 20YY) or a `GeneralizedTime` (`YYYYMMDDHHMMSSZ`).
- The README tells the owner to get certificates in Aplikacja Podatnika KSeF (`https://ap.ksef.mf.gov.pl`). The copy names it.

### 5.3 The app today

- **Snapshot (ADR-0006, ADR-0013).** `widget.json` is rewritten after every run, holds up to 8 invoices (newest first) with display-ready `seller`, `amount`, `issueDate` and `viewUrl`, and an optional `yearSummary {text, warning}`. Setup failures write it without a summary.
  - The widget decodes it with `JSONDecoder` (`widget/Shared/Snapshot.swift`), which ignores unknown keys. So an additive optional field is safe for the installed widget.
  - `WidgetModel` (`widget/Shared/WidgetModel.swift`) owns the widget's rules:
    - banner precedence: stale (≥ 3 h) > failed > partial;
    - the copy for a missing or unreadable snapshot;
    - rows (date `DD.MM`, URL only when `KsefLink.isAllowed`);
    - empty text and footer.
- **Menu (`widget/App/StatusMenu.swift`).** The menu is rebuilt in `menuNeedsUpdate` on every open. Today:
  - status line, then the notifications warning;
  - **Pobierz teraz**, **Ustawienia…**, **Otwórz folder faktur**, **Zakończ**.
  - The status line comes from `readSnapshotStatus` (KsefCore) and is replaced by `Pobieranie w toku…`, `Nie skonfigurowano…` or `Sprawdź połączenie…` in those states.
- **App target sources.** The app target compiles `App/` and `Shared/KsefLink.swift`. `KsefCore` cannot see `Shared/`.
- **Notifications.** They go through `Notifier.post`. The run's notify-once-a-day rule keys on `failureKey` (a KSeF API error by status, anything else by message).
- **Ledger (ADR-0013).**
  - `ledger.jsonl` is append-only; each line has keys `ksefNumber, subjectType, issueDate, invoiceType, currency, netAmount, grossAmount, vatAmount`.
  - `ledger-state.json` has keys `Subject2, Subject1, completeAt, skipped`.
  - Dedup is by subject + KSeF number, at write time.
  - The installed `yearSummary` sums every line in the file.
  - `syncLedger` starts at the later of the checkpoint and `yearStart(current year)`, so an older checkpoint is skipped.
  - Old lines are kept across years.
  - The idle cost is 3 metadata queries per run. The ledger pauses 500 ms before each of its queries.
- **Settings.** `settings.json` is decoded by a synthesized `Decodable`, so a new non-optional key would make every existing file "Uszkodzony plik ustawień". `SettingsFile.save` writes `nip, environment, startDate, dataDir, verified`. `saveSettings` keeps `verified` while the NIP and environment are unchanged.
- **Tests.** Counts today (`grep -c "func test"`): `KsefCoreTests` 260, `KsefWidgetTests` 46, `KsefAppTests` 7, `KsefE2ETests` 4. `TestCredentials` makes 30-day certificates at real time, while `RunTests` runs on a fake clock at 2026-11-26.

### 5.4 Tax rules relied on (not shown as advice; they shape the estimate only)

The statute texts could not be read: `eli.gov.pl` returned HTTP 500 and `isap.sejm.gov.pl` served a CAPTCHA. What follows was confirmed on podatki.gov.pl guidance pages, not in the acts. Article numbers not cited on those pages are marked.

| # | Rule | Source | Status |
|---|---|---|---|
| T1 | VAT is settled for monthly periods, or quarterly for "mali podatnicy" | podatki.gov.pl `podatki-firmowe/vat/informacje-podstawowe` ("Jeśli rozliczasz się za okresy miesięczne", "składasz deklaracje za okresy kwartalne", "Mali podatnicy … mogą również składać deklaracje kwartalne"); art. 99 | guidance only |
| T2 | VAT is paid by the 25th of the month after the month or quarter | same page; art. 103 not cited | guidance only; not used in the UI |
| T3 | The tax point is generally delivery or performance; for an advance, receipt of the advance | same page ("art. 19a"; "obowiązek podatkowy powstaje w dniu, w którym ją otrzymasz") | guidance only |
| T4 | Input VAT is deductible in the period when the obligation arose and the invoice was received, or in one of the next three periods (art. 86 ust. 10, 10b, 11) | — | **UNCONFIRMED** |
| T5 | A KSeF invoice counts as received on the day its KSeF number is assigned (art. 106na ust. 3) | — | **UNCONFIRMED** |
| T6 | Ryczałt revenue of an active VAT payer excludes output VAT | podatki.gov.pl `…/opodatkowanie-ryczaltem-od-przychodow-ewidencjonowanych` ("przychód z tej sprzedaży pomniejszasz o należny podatek VAT") | guidance only |
| T7 | Ryczałt is paid monthly (by the 20th) or quarterly (by the 20th after the quarter); quarterly is a separate choice (prior-year revenue ≤ 200 000 EUR or a new business), not tied to the VAT period | podatki.gov.pl `…/rozliczenie-przychodow-opodatkowanych-ryczaltem` | guidance only |
| T8 | Ryczałt rates depend on the activity (art. 12 ust. 1) | the guidance page prints no rates | rate list **UNCONFIRMED**, so the app takes a validated number (7.10) |

What the ledger approximates:

- It holds only `issueDate`, plus the KSeF number with its embedded date. Every figure is assigned to the **month of issue**.
- Output VAT and ryczałt revenue belong to the month of the tax point (T3, art. 14 of the PIT act via the ryczałt act, not confirmed). For an invoice issued after the service, that can be the previous month.
- Input VAT can be deducted no earlier than receipt, which is the KSeF date (T4, T5), and up to three periods later.
- The UI says this in one sentence (7.10).

## 6. Approaches considered

### 6.1 Menu data source (PR A)

- **(a) `KsefCore` reads `widget.json` into a menu model.** Rejected: it would restate every rule `WidgetModel` already has (link allow-list, date format, empty and banner copy), and a second set drifts.
- **(b) The app compiles `Shared/Snapshot.swift` and `Shared/WidgetModel.swift`, and a small pure `InvoiceMenu` maps `WidgetModel` onto menu items.** Chosen (O, S). One decoder and one set of rules. The mapping lives in `widget/App/InvoiceMenu.swift` (Foundation only), tested by `KsefAppTests`, which already compiles `App/SettingsView.swift`.
  - **This deviates from the AGENTS.md rule "new testable logic goes into `KsefCore` first"**, because the rules it reuses live in `Shared/`, which `KsefCore` cannot import.
  - `Shared/` was the other option: its tests sit next to the hostile fixtures. It was not chosen because the extension compiles all of `Shared/` and would carry dead menu code.

### 6.2 Remembering which certificate warnings were sent (PR A)

- **(a) A field in `widget.json`.** Rejected: a setup failure rewrites the snapshot without it, so the warning would repeat, and the widget's display contract would gain state.
- **(b) A key in `settings.json`.** Rejected: it mixes state into the settings contract and is rewritten by every **Zapisz**.
- **(c) No memory: notify on the run where `daysLeft` equals 30, 7 or 1.** Rejected: a Mac asleep that day misses the warning.
- **(d) UserDefaults in the shell.** Rejected: not testable in `KsefCore`.
- **(e) `certificate-reminder.json` in the app folder, keyed by the certificate's `notAfter`.** Chosen (S). A new certificate has a new `notAfter`, so the reminders start over with no reset code. Written 0600 like the other app-folder files.

### 6.3 Expiry: local hard stop vs. attempt then explain (PR A)

- **Local hard stop**: fail before any request when now ≥ `notAfter`. It saves one login attempt per hour. But a parser bug or a wrong clock turns a working certificate into a total outage, which is the anti-goal.
- **Attempt, then explain**: chosen (S). The run logs in as today. Only when login fails **and** now ≥ `notAfter`, the reason becomes the pinned Polish expiry message, and KSeF's original reason goes to the log. A nil `notAfter` never changes anything. A wrong clock can at worst mislabel a failure that happened anyway. **Sprawdź połączenie** goes through the same code, so it names the cause too.

### 6.4 Bringing existing ledger lines up to date with counterparties (PR B)

- **(a) Append a second, enriched line per invoice; the reader takes the last line per key.** Rejected:
  - a rollback to the installed build, whose `yearSummary` sums every line, would silently double-count;
  - every reader gains a "last wins" rule.
- **(b) Rebuild from scratch: move both files aside and resync.** Rejected:
  - the year totals vanish for at least one run;
  - in January, a resync from the current year's start would drop the previous year;
  - two backup files appear in the owner's folder.
- **(c) Enrich in place, with a separate backfill cursor.** Chosen (S), recorded in ADR-0015.
  - The live sync keeps its checkpoints and `completeAt`.
  - After the live sync, a one-time backfill walks the covered years with its own cursor per subject. For each window it atomically rewrites `ledger.jsonl`: the lines it found get their counterparty fields, and every other line stays byte for byte.
  - The file never holds two lines for one invoice, so a rollback reads it correctly; the installed decoder ignores the new keys.
  - It costs the same queries as (b) and resumes after a rate limit.
  - It is a one-time exception to "append-only".
- **(d) A separate `counterparties.jsonl`.** Rejected: two files to keep in step, and a new failure mode when only one is written.

### 6.5 Where the estimates live (PR B)

- **(a) In the snapshot, shown in widget and menu.** Rejected (O default, confirmed):
  - `run()` would need the tax settings;
  - the widget has no room;
  - one line cannot carry the disclaimer.
- **(b) Computed in `KsefCore` on demand when the window opens, from the ledger and settings.** Chosen (O). The window is a thin view over display-ready strings.

## 7. Decisions

### 7.1 Menu (PR A, item 12)

(O) The menu shows the widget's information below the existing status line. The source is `widget.json`, read with `SnapshotFile.load(from: paths.snapshot)` and `WidgetModel.make`. There is no second data path.

(S) Menu order, top to bottom. Items marked ⚠ carry the SF Symbol `exclamationmark.triangle` as their image:

1. the status line (unchanged);
2. the notifications warning (unchanged);
3. the certificate line (7.3; ⚠; enabled; opens **Ustawienia…**);
4. the snapshot banner (per the table below; ⚠; disabled);
5. the year summary line: `snapshot.yearSummary.text` verbatim (disabled; ⚠ when `warning`);
6. separator;
7. the invoice rows, all of them (up to 8, the snapshot's limit, the same as the large widget). Each title is `<seller> — <amount> — <DD.MM>`. Enabled, and opening the row's URL, only when `KsefLink.isAllowed`; otherwise disabled;
8. `Brak zapisanych faktur.` when `WidgetModel.emptyText` says so (disabled);
9. separator, **Pobierz teraz**, **Podsumowanie…** (PR B), **Ustawienia…**, **Otwórz folder faktur**, separator, **Zakończ**.

Items 6–8 are omitted when there are neither rows nor empty text. Items 4 and 5 are omitted when absent.

(S) Seller text in a row title: the title is one plain string, so a right-to-left override in a seller name could visually reorder the amount. The seller is therefore treated in this order:
1. every Unicode scalar of general category Cc becomes a space;
2. the bidi controls U+061C, U+200E, U+200F, U+202A–U+202E and U+2066–U+2069 are removed;
3. surrounding whitespace is trimmed;
4. it is cut to 40 characters (`Character`s): when longer, the first 39 plus `…`;
5. it is wrapped in U+2068 FIRST STRONG ISOLATE … U+2069 POP DIRECTIONAL ISOLATE.

`NSMenuItem.title` is plain text and is never parsed as markup; `attributedTitle` is never set. A click opens the URL through the same function as a widget click (`application(_:open:)`), which logs the host only.

(S) Which snapshot banner the menu shows. The status line already states some facts, so the menu shows `WidgetModel`'s banner text only where it adds something:

| Snapshot | Status line `Ostatnio … — <outcome>` (idle with a snapshot) | Any other status line (`Pobieranie w toku…`, not configured, not verified, `Jeszcze nie pobierano`) |
|---|---|---|
| missing | — | — |
| unreadable | `Nie można odczytać danych widżetu: <message>` | same |
| stale (≥ 3 h, any status) | `Dane nieaktualne — ostatnia aktualizacja DD.MM HH:mm` (the status line never says stale) | same |
| failed, fresh | — (the line already says `błąd: …`) | `Błąd pobierania: <reason>` |
| partial, fresh | — (the line already says `pobrano częściowo`) | `Pobrano częściowo — reszta przy następnym uruchomieniu.` |
| complete, fresh (with or without a certificate notice) | — | — |

The snapshot's certificate notice (7.3) is never shown as a menu banner, because the menu's certificate line reads the certificate itself. Rows, empty text and the summary line appear in every row of the table where the snapshot decoded.

(S) Unchanged: the menu-bar icon rule (warning icon on a failed snapshot) and the status line copy.

### 7.2 Certificate validity (PR A, item 9)

- (S) `Certificate` gains `notAfter: Date?`, parsed from the validity field after the issuer. Parsing is lenient: any problem gives nil and never throws, so a certificate the app accepts today is still accepted. It is never compared with the clock inside `Certificate` or `loadCredentials`, because the frozen fixtures expire on 2026-12-26.
- (S) `daysLeft` is the number of Europe/Warsaw calendar days from today's date to the expiry date: 0 when it expires today, negative after. `expired` means now ≥ `notAfter`. Dates are shown as `DD.MM.YYYY HH:mm` in Warsaw time, written `D` below.

### 7.3 Certificate warnings and pinned copy (PR A)

`N` is `daysLeft`. Every case where N > 30 and the certificate is not expired is "normal".

| Where | normal | 2 ≤ N ≤ 30 | N = 1 | N = 0, not expired | expired |
|---|---|---|---|---|---|
| Menu line (live, from the certificate file) | — | `Certyfikat KSeF wygasa za N dni (D)` | `Certyfikat KSeF wygasa jutro (D)` | `Certyfikat KSeF wygasa dziś (D)` | `Certyfikat KSeF wygasł D` |
| Settings window, under the certificate row (live) | `Ważny do D` (secondary) | `Ważny do D — wygasa za N dni. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.` (orange) | the same with `— wygasa jutro.` (orange) | the same with `— wygasa dziś.` (orange) | `Wygasł D — pobieranie nie działa. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.` (red) |
| Snapshot `certificateNotice` → widget banner | absent | `Certyfikat KSeF wygasa D — wybierz nowy w Ustawieniach.` | same | same | `Certyfikat KSeF wygasł D — wybierz nowy w Ustawieniach.` |

- (S) The snapshot notice uses the date, not a day count, because it is frozen when written. It changes at the next run, including the first run after a renewal. Until then the widget keeps the old notice (accepted; the menu and the settings window are live).
- (S) The settings line is also shown for a newly chosen, not yet saved certificate file, so the owner sees its validity before **Zapisz**.
- (O, S) **Notifications.** Title `KSeF: certyfikat wkrótce wygaśnie`, body `<menu line>. Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach aplikacji.`
  - The thresholds are 30, 7 and 1 days. The due threshold is the smallest of 1, 7 and 30 that is ≥ N.
  - It is sent unless `certificate-reminder.json` already records a threshold ≤ the due one for the same `notAfter`.
  - Only one notification is sent per check: a first look at 5 days left sends the 7-day one, never both.
  - Nothing is sent when N > 30 or after expiry (the failure path takes over).
  - The state `{"notAfter":"<ISO instant, KsefTime.iso>","threshold":<1|7|30>}` (compact, one newline) is written with `writePrivately` **only after** the notification was posted. A failed post logs `could not show the certificate reminder: <error>` and is retried at the next run.
  - A missing or unreadable state file counts as empty. A state with another `notAfter` counts as empty (new certificate).
  - The log line on send is `certificate reminder sent threshold=<t>`.
- (S) **When the reminder runs.** In `AppModel.fetch`, after `run()` (or `reportSetupFailure`) has returned and the widget reload was requested. So it runs after every hourly or manual run, even one that failed at setup. It runs only after the new-invoice notification, and never during **Sprawdź połączenie** (which does not go through `fetch`). The whole step is in `KsefCore` (`remindCertificateExpiry`) with injected `notify` and `log`.
- (S) The menu-bar icon does not change for an expiring certificate.

### 7.4 Expiry named in the failure (PR A)

(S) Per 6.3: when `authenticate` throws and now ≥ `notAfter`, `run()` logs `login failed with an expired certificate: <original errorMessage>` and fails with this reason:

`Certyfikat KSeF wygasł D. Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach.`

- It is a `KsefError`, so `failureKey` is the message, which is stable per certificate. A lasting expiry therefore notifies once a day under the existing rule.
- A login that succeeds after `notAfter` continues normally.
- The connection check shows `Błąd: Certyfikat KSeF wygasł D. …`.

### 7.5 Snapshot field (PR A, ADR-0014)

- (S) `widget.json` gains an optional string `certificateNotice`, written after `yearSummary` and omitted when nil.
- `run()` computes it at the end from `options.certificateURL` and the end time. It is present from N ≤ 30, and also after expiry.
- `reportSetupFailure` writes none: its failed banner already wins.
- A snapshot without it is byte-identical to today (the frozen golden stays).
- (S) The widget (`Snapshot.certificateNotice`, `var`) shows it as the **lowest-priority** banner, tone `.warning` (orange): stale > failed > partial > certificate.
  - The medium widget then shows 1 invoice row when it also has the summary footer, and 2 without it.
  - That lasts up to 30 days (accepted; rendered for review).
- The installed widget ignores the field.

### 7.6 Ledger counterparties (PR B, item 4, ADR-0015)

(S) **New lines.** Each new line gains three keys after `vatAmount`, the last two omitted when null:
- `counterpartyType`: `Nip` for purchases; the buyer identifier's `type` verbatim for sales;
- `counterpartyId`: the seller's `nip`, or the buyer identifier's `value`, verbatim;
- `counterpartyName`: the seller's or buyer's `name`, verbatim.

The presence of `counterpartyType` is the only marker of a line that carries its counterparty, so a `None` buyer with a null name still has it. Example:

```
{"ksefNumber":"5265877635-20261120-0123456789AB-CD","subjectType":"Subject2","issueDate":"2026-11-20","invoiceType":"Vat","currency":"PLN","netAmount":43.6,"grossAmount":53.63,"vatAmount":10.03,"counterpartyType":"Nip","counterpartyId":"1111111111","counterpartyName":"Sprzedawca"}
```

(S) **Decoding.** `InvoiceMetadata` gains an optional `buyer` (`identifier {type, value?}`, `name?`).
- It is decoded leniently, like the summary fields: a missing or malformed `buyer` becomes nil, so the download never fails on it.
- A sales invoice whose buyer is nil, or has no `type`, gets a line without counterparty keys. It is summed as today and shown under "Kontrahent nieznany".

(S) **Old lines** (no `counterpartyType`) decode as today and are summed as today.

(S) **State.** `ledger-state.json` gains keys. The key order becomes `Subject2, Subject1, completeAt, since, counterpartiesAt, backfill, skipped`; absent keys are omitted.
- `since` (number): the first year the ledger covers from its 1 January.
  - When absent, it is inferred. Take the earliest date embedded in the lines' KSeF numbers (`<NIP>-<YYYYMMDD>-…`); its year, plus one when that date is 31 December. With no lines at all, it is the current Warsaw year.
  - The plus-one absorbs an invoice stored in the first Warsaw hour of 1 January, whose KSeF date may be 31 December (whether that date is UTC or Warsaw time is **UNCONFIRMED**).
  - It is written with the next state write.
- `counterpartiesAt` (ISO instant): when every line from `since` on carried its counterparty, as far as KSeF gives one.
- `backfill` (`{"Subject2": "<cursor>", "Subject1": "<cursor>"}`): the backfill's progress, removed when it completes.

(S) **The live sync floor changes** (supersedes ADR-0013's start rule). Each subject starts at its checkpoint, or at `yearStart(since)` when there is none. An older checkpoint is no longer skipped.
- This closes a hole: invoices stored between the last run of a year and Warsaw midnight on 1 January were never listed. In January they make up the "previous period".
- After a long pause the ledger resumes at its checkpoint. That costs more windows and may hit the limit; it then resumes next hour.

(S) **The backfill.** After the live sync of both subjects has completed in a run, and only while `counterpartiesAt` is absent and some line lacks `counterpartyType`, the ledger walks each subject (`Subject2`, then `Subject1`):
- It starts at its `backfill` cursor, or at `yearStart(since)`, using the same window walk and the 500 ms pacing.
- For every listed invoice:
  - one whose line lacks `counterpartyType` is enriched;
  - one not in the ledger at all is added, exactly as the live sync would add it (including skip handling);
  - anything else is left alone.
- After each window it rewrites `ledger.jsonl` atomically (`writeAtomic`). Enriched lines get the new keys; every other line keeps its original bytes. Then it writes the cursor.
- When both subjects reach the open window: `counterpartiesAt = now`, and `backfill` is removed.
- When no line lacks `counterpartyType` and `counterpartiesAt` is absent (a fresh ledger), `counterpartiesAt` is written at the next complete live sync, without a backfill. So a later line without a buyer never starts one.
- A rate limit or an error stops only the backfill, with the log line `ledger backfill <Subject> stopped: <reason>`, and it resumes from the cursor next run. It never changes the run's outcome, `completeAt` or the summary line.
- Restarting is idempotent: an already enriched line is left alone.

(S) **Cost of the backfill**, in metadata queries in the first run after installing PR B, against 20 per hour; an idle run uses 3:

| When | Download | Live sync | Backfill | Total |
|---|---|---|---|---|
| 1–26 December 2026 (`since` 2026) | 1 | 2 | 4 + 4 | **11** |
| 27–31 December 2026 | 1 | 2 | 5 + 5 | **13** |
| January 2027 | 1 | 2 | 5 + 5 (2026-01-01 to today) | **13** |

If the owner pressed **Pobierz teraz** several times in the same hour, it continues the next hour.

(S) **During the backfill** the summary line and the month table are unaffected: every invoice is already counted. Only the top lists show the note in 7.9.

### 7.7 Settings (PR B, item 3)

(O, S) Two optional keys in `settings.json`, written after `verified` only when set: `"vatPeriod": "monthly" | "quarterly"` and `"ryczaltRatePermille": <1…1000>` (an integer: tenths of a percent, so 8,5 % is 85). Old files lack them and load unchanged, with `verified` intact.
- `vatPeriod` nil means monthly.
- `ryczaltRatePermille` nil means the ryczałt estimate is not shown.
- A value out of range makes the file "Uszkodzony plik ustawień" as any other invalid field does.

Settings window, after **Folder faktur**:

- **Rozliczenie VAT**: a segmented control, `Miesięcznie` / `Kwartalnie`.
- **Stawka ryczałtu (%)**: a text field, 80 pt wide.
  - Caption: `Do szacunku w oknie Podsumowanie. Przy kilku stawkach wpisz główną — wynik będzie przybliżony.`
  - Accepted input: empty (not set), or `12`, `8,5`, `8.5`, `12 %`, `12%` (surrounding spaces ignored, at most one decimal, range 0,1–100).
  - Anything else fails **Zapisz** with `Stawka ryczałtu: wpisz liczbę od 0,1 do 100, np. 12 lub 8,5.`
  - Shown back as `12` or `8,5`.
- Saving keeps `verified` exactly as today.

The rate is a number, not a list of statutory rates, because the list could not be confirmed (5.4 T8).

(S) **Assumption (O's wording), to be confirmed by the owner:** the ryczałt estimate uses the same period as VAT. T7 says the ryczałt period is a separate choice. If the owner's two periods differ, the ryczałt estimate covers the wrong span.

### 7.8 ADRs

- **ADR-0014** (PR A): the optional `certificateNotice` snapshot field and the app-folder reminder state; expiry named after a failed login, not as a local stop.
- **ADR-0015** (PR B): ledger lines with counterparties, `since`, the continuous floor, and the one-time in-place enrichment. ADR-0015 supersedes ADR-0013's start rule and its strict append-only rule. ADR-0013's status becomes `accepted; start rule and append-only amended by ADR-0015`, in its status line and its `ADR.md` row.
- No ADR for the menu, the window or the settings keys (additive, optional, UI).

### 7.9 The Podsumowanie window (PR B, item 4)

(O) A new menu item, **Podsumowanie…** (enabled when the settings are ready), opens a window titled `Podsumowanie KSeF`, about 760 pt wide, its content in a vertical scroll view.
- (S) The content comes from one `KsefCore` call, `loadSummary(settings:now:)`, which returns display-ready strings.
- (S) The call runs the folder identity check read-only (`checkDataFolder`) before it reads anything, as `run()` does.
- (S) The window loads when shown and again after every run ends while it is visible. While a run is in progress it shows `Trwa pobieranie — podsumowanie odświeży się po jego zakończeniu.` and loads when the run ends, so it never reads a file the run is appending to.

**Notice line** at the top:

| State | Text | Tone |
|---|---|---|
| identity or ledger unreadable | `Podsumowanie niedostępne: <errorMessage>`; nothing else is shown | red |
| ledger never completed (same rule as the summary line) | `Podsumowanie w przygotowaniu — pierwsze pobranie z KSeF jeszcze się nie zakończyło.`; nothing else is shown | orange |
| otherwise | `Stan na DD.MM HH:mm` (`completeAt`, Warsaw) | secondary |
| skipped invoices exist | an extra line `Pominięte faktury z nieprawidłowymi metadanymi: N (nie są wliczone).` | orange |

**Years.** The current Warsaw year, plus the previous year when `since` ≤ that year. With two years, a segmented picker shows them (`2026`, `2025`), current first and selected.

**Month table** for the selected year.
- Rows: `Styczeń` … `Grudzień`, up to the current month for the current year and all twelve for the previous year, then `Razem`.
- Columns: `Miesiąc`, `Wydatki netto`, `Przychody netto`, `VAT naliczony`, `VAT należny`, `Różnica`.
- By `issueDate`, from all lines of the side: `Subject2` for expenses and input VAT, `Subject1` for incomes and output VAT. Corrections count with their sign.
- Net cells show the PLN sum (`formatAmount`), then one line `+ <amount> <CODE>` per other currency with a non-zero sum, codes ascending, never converted.
- VAT cells sum `vatAmount` of every line, foreign currencies included (5.1).
- `Różnica` = output VAT − input VAT.
- Caption under the table: `Netto w złotych; kwoty w innych walutach pod kwotą w złotych, bez przeliczania. VAT w złotych dla wszystkich faktur. Różnica = VAT należny − VAT naliczony.`

**Top lists** for the selected year, side by side: `Najwięksi dostawcy` (from `Subject2`) and `Najwięksi klienci` (from `Subject1`), five rows each.
- Grouped by `counterpartyType` + `counterpartyId`. Lines whose identifier is null or `None` form one group; lines without a counterparty form another.
- Ranked by PLN net sum descending, then by label; groups whose every sum is zero are left out.
- Label: the last non-empty `counterpartyName` of the group in file order. Fallbacks: `NIP <id>`; `VAT UE <id>`; `Identyfikator <id>` (`Other` or any unknown type); `Nabywcy bez identyfikatora` (null id or `None`); `Kontrahent nieznany` (no counterparty).
- Amount: the PLN sum, then ` + <amount> <CODE>` for other currencies (`formatTotals`). Count: `1 faktura`, `2 faktury`, `5 faktur` (the existing Polish plural rule).
- `Brak faktur.` when empty.
- While `counterpartiesAt` is absent: `Kontrahenci są uzupełniani po aktualizacji — listy mogą być niepełne do końca pierwszego pobrania.`

Every name and dynamic string is `Text(verbatim:)`, one line, tail-truncated, with the full text as `.help`.

### 7.10 Estimates (PR B, item 3)

(O, S) Above the year section, under the heading `Szacunek podatków`, there are two cards: the current period and the previous period. The period is the Warsaw calendar month, or the calendar quarter with `vatPeriod` quarterly. Lines are summed by `issueDate`.

Card title:
- monthly: `<Miesiąc> <YYYY>` (`Grudzień 2026`);
- quarterly: `I kwartał 2026` … `IV kwartał 2026`;
- the current period adds ` (okres trwa)`.

The **VAT** line, with A = Σ `vatAmount` of `Subject1` lines in the period (all currencies) and B = Σ `vatAmount` of `Subject2` lines:
- `VAT należny <A> − VAT naliczony <B> = do zapłaty <A−B>` when A − B ≥ 0;
- `VAT należny <A> − VAT naliczony <B> = nadwyżka naliczonego <B−A>` otherwise.

The **ryczałt** line, with P = Σ `netAmount` of `Subject1` lines in **PLN** in the period:
- `Ryczałt <r>%: przychód netto <P> × <r>% = <T>`, where `<r>` is `12` or `8,5` and T = max(0, P × permille / 1000), rounded half away from zero to whole grosze;
- without a rate: `Ryczałt: ustaw stawkę w Ustawieniach, aby zobaczyć szacunek.`

Notes, each its own line, only when they apply:
- `Pominięte w ryczałcie: <n> <faktura|faktury|faktur> w innych walutach (<sums>)`. `<sums>` is the non-PLN totals joined by ` + `, for example `1200,00 EUR + 99,00 USD`.
- `W tym okresie są faktury zaliczkowe lub rozliczeniowe (<n>) — kwoty mogą być policzone podwójnie.` (types `Zal`, `Roz`, `KorZal`, `KorRoz`).

When the period starts before `yearStart(since)`, the card shows only `Brak danych za ten okres: podsumowanie obejmuje faktury od 1 stycznia <since>.`

How each invoice type enters the figures (S):

| Types | Month table and VAT estimate | Ryczałt estimate | Confirmed? |
|---|---|---|---|
| `Vat`, `VatPef`, `VatPefSp` | as reported | PLN only | `Vat` on TEST; PEF **UNCONFIRMED** |
| `Kor`, `KorPef` | with their sign | with their sign | `Kor` on TEST; `KorPef` **UNCONFIRMED** |
| `Zal`, `Roz`, `KorZal`, `KorRoz` | as reported, flagged by the note | same | double counting **UNCONFIRMED** (5.1) |
| `Upr` | as reported (net may be 0) | same | **UNCONFIRMED** |
| `VatRr`, `KorVatRr` | as reported | same | meaning of `vatAmount` **UNCONFIRMED** |

The ledger keeps `invoiceType`, so a changed rule needs no refetch.

**Disclaimer**, always under the cards (caption, secondary), pinned:

> To szacunek, nie rozliczenie podatkowe. Liczony tylko z faktur w KSeF, według miesiąca wystawienia faktury — VAT i przychód mogą należeć do innego miesiąca (np. gdy fakturę wystawiasz po wykonaniu usługi), a VAT naliczony można odliczyć także później. Nie uwzględnia sprzedaży zaewidencjonowanej tylko na kasie fiskalnej, zakupów spoza KSeF (np. z zagranicy), ograniczeń w odliczaniu VAT (np. 50% przy samochodach), składek ZUS i zdrowotnej ani innych odliczeń. VAT obejmuje faktury w walutach obcych (KSeF podaje VAT w złotych); ryczałt liczony jest tylko z faktur w złotych. Ryczałt liczony za ten sam okres co VAT i według jednej stawki — przy kilku stawkach to przybliżenie. Sprawdź kwoty w swojej ewidencji lub u księgowej.

### 7.11 Estimate in the menu or widget

(O default, kept) No. It would need the tax settings in `run()` and the snapshot, and one line cannot carry the disclaimer. The window is one click away from the menu.

### 7.12 Room for items 1 and 13

- The Podsumowanie window is a SwiftUI view, `SummaryView`, over plain values in its own `NSWindow` controller. A later main window with a sidebar (invoices with PDF, summary) can host the same view unchanged.
- The ledger now carries counterparties and the KSeF number, which an invoice list can show.
- Nothing here assumes one NIP beyond what already exists. The settings keys are per settings file, the reminder state is keyed by certificate, and the window reads the folder of the current settings.

## 8. Risks

- **Expiry wording.** The expiry message depends on the local clock and on parsing `notAfter`; a failure that has another cause after the expiry date is still labelled as expiry. KSeF's own answer is UNCONFIRMED (5.2).
- **Widget rows.** The certificate banner takes one medium-widget row for up to 30 days.
- **Backfill cost.** It costs 11–13 metadata queries in its first run (7.6). A rollback to the installed build keeps working, but that build rewrites `ledger-state.json` without the new keys, so a later re-upgrade runs the backfill again (idempotent, same cost).
- **Rewrites.** The in-place rewrite of `ledger.jsonl` is atomic but rewrites the whole file once per backfill window. A crash between the rewrite and the cursor write repeats a window, with no effect.
- **Estimate accuracy.** By issue date (5.4), only KSeF, a single rate and an assumed shared period (7.7). PEF, FA_RR and Zal/Roz amounts are UNCONFIRMED. The disclaimer and notes say so.
- **VatUe shape.** The VatUe identifier shape is UNCONFIRMED; the TEST probe prints it, and it does not affect grouping.
- **Concurrent reads.** The window reading the ledger while a run appends is avoided by not loading during a run (7.9).
- **Frozen fixtures.** The fixture certificates expire on 2026-12-26; tests use them only with fixed clocks.
- **Builds.** Building the app registers a second copy with macOS. Each plan builds it once, at the end.

## 9. Left to the builder

Names of private helpers; the order of tests inside a file; exact log wording beyond what is pinned; SwiftUI layout details (spacing, column widths) within the pinned structure.

## 10. Only the owner can verify

After **PR A** (`scripts/build-app.sh --install`):
1. The menu shows the summary line and up to 8 invoices. Each one opens its KSeF page in the browser, and the summary line looks like the widget's, light and dark.
2. Menu, settings line and widget banner with the real certificate:
   - the settings window shows `Ważny do <their date>`;
   - nothing is shown in the menu or widget while it has more than 30 days left;
   - the 30-day notification and the banner appear when it reaches 30 days (it may already be within 30 days).
3. Real seller names (long, with diacritics) read well in the menu.

After **PR B**:
4. The first run after the update completes the backfill (top lists without the "uzupełniani" note). It uses up to 13 metadata queries, and no other file in the invoice folder changes apart from the two ledger files.
5. The month table matches their records by month, and the top lists name their real suppliers and clients.
6. With their period and rate set, the VAT and ryczałt estimates are in the right range for a closed period they know. They answer the questions in 11.

## 11. Questions only the owner can answer

1. Do they settle VAT monthly or quarterly, and ryczałt monthly or quarterly? If the two differ, the ryczałt estimate needs its own period setting (a follow-up).
2. Which ryczałt rate(s) apply? With several, which one should be entered?
3. Do they issue invoices after the month of the service (which shifts output VAT and revenue to the following month in the estimate)?
4. Do they have foreign-currency sales? If so, is leaving them out of the ryczałt estimate (with the note) acceptable, or do they want an NBP-rate conversion later (a new decision: network access to NBP)?
