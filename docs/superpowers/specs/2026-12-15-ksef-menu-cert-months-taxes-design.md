# KSeF safety foundation, menu parity, credential validity, month breakdown and tax estimates — design

Date: 2026-12-15 (revised the same day after the architecture review)
Status: scope chosen by the owner. Direction and sequencing are set by the architecture review's consensus, adopted by the orchestrator (C). The owner answered the review's open decisions (D): no Developer ID (corrected), store sales XML, allow estimate exclusions. Technical calls are by the orchestrator (O); details are by the spec author (S).

## 1. Intent

The owner picked items from a list of extension ideas. Four reviewers then examined the code: structure, persistence, security, runtime and delivery. Their agreed direction ("the consensus", C) is to evolve rather than restructure: a small safety pull request first, then the foundation items ride with the feature that first needs them. This design covers three pull requests, in this order:

- **PR 0 — safety.** It must be installable by the owner before 31 December 2026.
  - The ledger no longer loses the end of the old year (P4).
  - No saved invoice goes unannounced, including when the app quits mid-run (P1).
  - Persisted formats can evolve without making the owner's files unreadable (P2, with P3's rule on fixtures).
- **PR A — F1.** (12) The menu-bar menu shows what the widget shows, and (9) the owner is warned before the KSeF credential expires. It carries the foundation items P6, P7, P9, P10, P14 and P15.
- **PR B — F2.** (4) A month-by-month breakdown with the largest suppliers and clients, and (3) VAT and ryczałt estimates. It carries P12 with `formatVersion`, P5, P13 and P8. With the owner's decisions it also adds:
  - the stored XML of sales invoices (D2);
  - excluding single purchase invoices from the estimates (D3).

The owner is a Polish sole proprietor (JDG) on ryczałt and an active VAT payer, and uses the app daily against production KSeF. Items (1), the invoice view with PDF (F3), and (13), a packaged release with updates and multi-NIP support, come later. Nothing here may block them (7.15).

P-numbers and K-numbers refer to the review's digest and consensus. The P and K items this design adopts are summarised in 5.5.

## 2. Goals

1. **PR 0.**
   - The ledger records every invoice stored around New Year.
   - Every invoice saved to the index is announced (report and notification) at least once, even after a quit, crash or reinstall mid-run.
   - Today's real file shapes are frozen as fixtures that must keep loading.
   - `saveSettings` never drops a field it does not know.
2. **PR A.**
   - The app is fully usable without the widget: the menu shows the summary line and the latest invoices from the snapshot, through the widget's own `WidgetModel`.
   - One health model, rendered alike by the icon, the menu and the widget banner, includes the credential's validity:
     - notifications at 30, 7 and 1 days, each sent once per certificate;
     - a visible state from 30 days down;
     - after expiry, a failure that names the cause.
   - The shell's decisions are tested in Core.
   - CI lays out every view.
   - The running build can be identified.
3. **PR B.** A **Podsumowanie** window shows, from a ledger that now records counterparties:
   - a month table;
   - the largest suppliers and clients (grouped by identifier, never by name);
   - the VAT and ryczałt estimates for the current and the previous period, clearly labelled as estimates.
4. Every suite stays green after each commit. Every PR passes `.github/workflows/ci.yml`.

## 3. Non-goals

- F3 (invoice view, PDF), a packaged release, multi-NIP, the dead-man notification (P11: a follow-up after PR A, pending the owner's delivery check), P16, P17, log redaction, a debug variant (K5), token authentication (K6: research only).
- No currency conversion, no health-insurance or income thresholds, no ZUS, no tax deadlines or tax advice in the UI. No estimate in the menu or the widget.
- No new settings in PR 0 or PR A. PR B adds exactly two.
- No change to the formats of `index.jsonl`, `state.json`, `invoices/` or `reports/`. `identity.json` only gains `formatVersion` (PR B).
- No edit of accepted ADRs 0001–0013 or of the historical specs and plans (C: accepted ADRs are merged history). New decisions get new records.
- No notification, report entry or index entry for sales invoices, even though their XML is now stored (7.13.1).

## 4. Anti-goals

- **Silent failure.** Every state the app knows is visible where its data would be. Nothing may live only in the unified log (C, K4).
- **Unannounced invoices.** An invoice in `index.jsonl` that the owner was never told about.
- **Breaking the fetch.** Nothing new may:
  - make a run fail that would have succeeded;
  - delay the new-invoice notification;
  - run during **Sprawdź połączenie** (except naming an expired credential in its failure);
  - hold the app's termination for more than a few seconds.
- **Misreading old files.** Files written by the installed version are read correctly, and the installed widget keeps working with a newer snapshot. Readers ignore unknown keys, so a rollback stays safe.
- **Markup or spoofing from invoice data.** Names are attacker-controlled: anyone can invoice this NIP. Control and bidi characters are stripped where the snapshot is written and where text is rendered, and a NIP stands beside names.
- **Tax advice.** Every PR B figure is labelled an estimate, with the reasons.
- **Money in binary floating point.** Sums are in integer grosze.

## 5. Constraints and recon facts

Sources (fetched 2026-12-15):

- "OpenAPI": the TEST OpenAPI, `https://api-test.ksef.mf.gov.pl/docs/v2/openapi.json`, API 2.11.0.
- "docs": the official docs repository `CIRFMF/ksef-api`, default branch.
- "podatki.gov.pl": the Ministry's guidance pages, listed in 5.4.
- "spec 2026-11-27": facts observed on TEST.
- "review": the architecture review's digest and consensus; each claim used here was re-checked against the code (5.5).

### 5.1 Metadata: counterparties and amounts

- `InvoiceMetadata.seller` (required) is `{nip (required), name (nullable, ≤ 512)}`.
- `InvoiceMetadata.buyer` (required) is `{identifier (required): {type (required), value (nullable, ≤ 50)}, name (nullable, ≤ 512)}`, with `type` one of `Nip`, `VatUe`, `Other`, `None` (OpenAPI `InvoiceMetadataBuyer`, `InvoiceMetadataBuyerIdentifier`, `BuyerIdentifierType`).
  - **UNCONFIRMED:** whether a `VatUe` value carries the country prefix, and whether `value` is null or absent for `None`. Values are stored verbatim; the PR B TEST probe prints them.
- `permanentStorageDate` is required (`date-time`).
- `vatAmount` is "Łączna kwota VAT wyrażona w PLN". Net and gross carry no currency note.
  - Observed on TEST 2026-11-27: a EUR invoice had net and gross in EUR and `vatAmount` = its `P_14_1W`.
  - **UNCONFIRMED:** `vatAmount` when the issuer omitted `P_14_xW`.
- Corrections:
  - `Kor` arrives with its sign (TEST);
  - **UNCONFIRMED** for `KorZal`, `KorRoz`, `KorPef` and `KorVatRr`.
- **UNCONFIRMED** (spec 2026-11-27, 5.2):
  - `Zal` + `Roz` may count twice;
  - `Upr` may lack net;
  - FA_RR and PEF semantics are undocumented.

### 5.2 Credential (certificate) validity

- The app authenticates with a stored KSeF certificate (ADR-0002) and can read its `notAfter` offline. Token authentication (K6) is research only. The model is named "credential validity", so a later token mode plugs in with its own `validUntil`.
- KSeF's answer for an expired certificate is **UNCONFIRMED**. It is either the status poll's code 460, "Uwierzytelnianie zakończone niepowodzeniem z powodu błędu certyfikatu", with a detail such as "Nieważny certyfikat", or 400 / 21115, "Nieprawidłowy certyfikat.", at upload (OpenAPI). Neither says "wygasł".
  - LibreSSL 3.3.6 cannot make an expired certificate: `-days 0` and negative values fall back to 30. So there is no TEST probe.
- The frozen fixture certificates (`xades-*.json`) have `notAfter` 2026-12-26T18:29:26Z (UTCTime). No code may check them against the wall clock.
- A 9000-day `/usr/bin/openssl` certificate ends in 2051, so its `notAfter` is a GeneralizedTime.
- In the DER, the validity `SEQUENCE {notBefore, notAfter}` follows the issuer.
- The README directs the owner to Aplikacja Podatnika KSeF for certificates.

### 5.3 The app today (re-checked)

- **Announcement.** `run()` announces only after the whole download:
  - `syncInvoices` saves each invoice (XML, then the index line, `Store.saveInvoice`) and collects them;
  - the report section and the notification are written afterwards (`Run.swift:107-117`).
  - A quit, crash or reinstall between a save and that point leaves invoices in `index.jsonl` that the next run treats as known and never announces.
  - The app has no `applicationShouldTerminate` (`widget/App/`). `scripts/install-app.zsh:12-18` asks the app to quit and gives up after 10 s.
- **Ledger.**
  - `syncLedger` starts at the later of the checkpoint and `yearStart(current year)` (`Ledger.swift:170-175`). The first run of a new year therefore skips everything stored after the old year's last checkpoint.
  - Ledger lines are deduplicated only when written; `yearSummary` sums every line.
  - A torn last line makes `ledger.jsonl` or `index.jsonl` unreadable (`readIndex`, `Ledger.open`).
- **Schemas.**
  - `Settings`, `LedgerEntry`, `LedgerState` and `FolderIdentity` use synthesized or strict decoders. A new non-optional field would make the owner's existing files unreadable.
  - `saveSettings` rebuilds `Settings` from the draft (`SettingsSave.swift:36-38`), so a field the draft lacks would be reset.
  - Writers are pinned byte for byte to `formats.json` (`StoreTests`, `WidgetSnapshotTests.testWritesTheTypeScriptBytes`). Its snapshot golden has a seller containing `\n`, `\t` and `\u0001`.
- **Snapshot (ADR-0006, ADR-0013).**
  - `widget.json` is display data for the widget, and also the scheduler's last-run clock (`RunSchedule.lastRunAt`) and the failure-dedup memory (`readPreviousFailure`).
  - The writer (`Core/WidgetSnapshot.swift`) and the decoder (`Shared/Snapshot.swift`) are pinned by separate hand-copied JSON.
  - The installed widget's `JSONDecoder` ignores unknown keys.
  - `WidgetModel` (Shared) owns the banner precedence (stale > failed > partial), the missing and unreadable copy, the row format and the link allow-list.
- **App shell.**
  - The app compiles `App/` and `Shared/KsefLink.swift`. `KsefAppTests` compiles only `App/SettingsView.swift`.
  - The tick, `menuContent` and the settings state live in `App/` with no tests.
  - The icon warns only on `failed` and is refreshed only on events.
  - `RunGate` has no start time.
  - Unattended runs read the Keychain and may raise a prompt inside the gate. `performSave` requests notification authorization while holding the gate.
  - A launch-time password read can overwrite a newer saved password in the cache (`AppDelegate.prepareConfiguredLaunch`, `AppModel.cache`).
- **CI.** CI selects exactly Xcode 27.2. It skips every render test (no render directory set). The build script checks the hardened runtime and the absence of `get-task-allow`, but not the exact entitlements. `install_app` deletes the old bundle before copying the new one. Version numbers are fixed at 1.0 (1).
- **Test counts** (`grep -c "func test"`): `KsefCoreTests` 260, `KsefWidgetTests` 46, `KsefAppTests` 7, `KsefE2ETests` 4.

### 5.4 Tax rules relied on (estimates only; not advice)

The statute texts could not be read: `eli.gov.pl` returned HTTP 500 and ISAP served a CAPTCHA. What follows is from podatki.gov.pl guidance pages.

| # | Rule | Status |
|---|---|---|
| T1 | VAT periods are monthly, or quarterly for "mali podatnicy" (`podatki-firmowe/vat/informacje-podstawowe`) | guidance only |
| T2 | VAT is paid by the 25th after the month or quarter | guidance only; not used in the UI |
| T3 | The tax point is delivery or performance; for an advance, receipt of the advance | guidance only |
| T4 | Input VAT is deductible in the period of receipt or one of the next three (art. 86 ust. 10, 10b, 11) | **UNCONFIRMED** |
| T5 | A KSeF invoice counts as received on the day its KSeF number is assigned (art. 106na ust. 3) | **UNCONFIRMED** |
| T6 | Ryczałt revenue of a VAT payer excludes output VAT (`…/opodatkowanie-ryczaltem-od-przychodow-ewidencjonowanych`) | guidance only |
| T7 | Ryczałt is paid monthly by the 20th, or quarterly as a separate choice, not tied to the VAT period (`…/rozliczenie-przychodow-opodatkowanych-ryczaltem`) | guidance only |
| T8 | The ryczałt rate list (art. 12 ust. 1) | **UNCONFIRMED**, so the rate is a validated number |

The ledger supplies the issue date (and the KSeF number's date). Every figure is assigned to the **month of issue**, which approximates the tax point (T3) and the deduction period (T4, T5). The UI says so.

### 5.5 The review's agreed direction, as applied here (C)

- **Evolve, do not restructure.** JSON-lines files stay the source of truth. The AppKit delegate stays, with hosted SwiftUI views. The widget extension keeps not linking `KsefCore`.
- **K1 (c).** New control state goes only into the private app folder; `widget.json` gets no new control state. The scheduler clock and failure-dedup memory stay where they are until the health model rewrites that code. The snapshot folder and file become 0700/0600 (PR A).
- **K2 (a).** The menu renders the snapshot through `WidgetModel` (`Shared` compiled into the app). The display-safe text rule (P14) is applied where the snapshot is written.
- **K3 (c).** F2 aggregations are on-demand Core queries over the ledger. They are cached until a run finishes and loaded off the main thread. No derived file is written, and nothing derived goes into the widget-readable folder.
- **K4.** Logs stay readable, and no new log file is added. Every reason that today lives only in the log (setup failures, ledger stops) must also reach a visible place. PR 0 and PR A put new reasons in the report, menu or window, never only in the log.
- **K5 (not now).** No debug variant.
- **K6 (c, research).** The model is "credential validity". Developer ID: the owner has none of their own, so the app stays ad hoc (D1).
- **K7 (c).** PR 0 first, then the foundation items ride with F1 and F2 as listed in section 1.
- **Process.** Every PR gets a docs check: statements in README/AGENTS.md about behaviour must cite a Core function with a test, or be removed.

The owner's decisions on the review's open questions (D):
1. **Developer ID install: no** (corrected by the orchestrator). The owner has no Developer ID of their own, so ad-hoc signing stays the normal path; an identity that belongs to an employer or a client must never be used for this app.
   - Ad hoc stays the normal install path (`scripts/build-app.sh --install`). The script's optional identity parameter stays as it is.
   - The README gains one sentence: never sign a personal app with an employer's or a client's identity.
   - With ad hoc, the Keychain asks again after every rebuild (TN3127: an ad-hoc DR "is tied to that specific version of the code"). That makes P9 essential: unattended runs never raise or wait on a Keychain prompt, and a held gate shows as "run stuck" (PR A, 7.9, 7.8).
   - **Optional self-signed identity: UNCONFIRMED, not in the README.** The question was whether a self-signed code-signing certificate, made once by the owner in Keychain Access, would give the app a stable designated requirement, so that "Zawsze pozwalaj" survives rebuilds. Apple's documentation does not settle it:
     - TN3127 (`developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements`) says only that `codesign` "applies a default designated requirement based on the code signing identity you supply", and shows Apple-issued identities only.
     - TN3137 (`…/tn3137-on-mac-keychains`) says the file-based keychain "uses access control lists (SecAccess)", without tying them to the DR.
     - TN3161 (`…/tn3161-inside-code-signing-certificates`) says `codesign` builds a chain to a trusted anchor and can fail with `unable to build chain to self-signed root`.
     - Library validation under the hardened runtime blocks loading libraries "unless they're either signed by Apple or signed with the same Team ID" (the `com.apple.security.cs.disable-library-validation` page). This app loads no non-system library (`KsefCore` is static, and the widget is a separate process), so it would not apply.
     - Whether chronod loads a widget extension signed by a non-Apple identity is not documented.

     If the owner wants to try it, the script's existing identity parameter would accept such an identity. Confirming it is an owner experiment, not a plan step.
2. **Store sales XML too: yes** (PR B, 7.13.1, ADR-0019).
3. **Exclude single purchase invoices from the tax estimates: yes** (PR B, 7.12.1).

Re-checked against the code, with three corrections (S):

- **P15.** "Stamp `git describe --dirty` into the bundle version" cannot be applied literally. `CFBundleVersion` must be one to three period-separated integers. So the build number becomes the commit count, and the `git describe` string goes into a custom Info.plist key (7.10).
- **P7 and P10 tension.** P7 says "move `menuContent` into Core", while P10 and K2 put the health model and the menu's view model in `Shared`, which Core cannot import. Split: the settings state, the tick decision and the status-line inputs move into Core (P7); the issue list and the invoice rows are built in `Shared` (P10, K2).
- **P14 changes a frozen golden.** Applying P14 where the snapshot is written changes the frozen snapshot golden's bytes, because its first seller holds `\n`, `\t` and `\u0001` (`formats.json` `snapshotJson`). This needs PR 0's rule that inherited data-format fixtures are read-compatibility goldens (7.3). The writer test then expects that seller sanitised, and the fixture itself stays untouched and must still decode.

## 6. Approaches considered

### 6.1 Announcement guarantee (PR 0, P1)

- **Delay termination until the run ends.** Alone it fails: runs can wait minutes on a rate limit, install waits 10 s, and crashes are not covered.
- **Announce at save time, per invoice.** It changes the notification contract (one notification per invoice) and still loses a save that crashes before its notification.
- **A persisted "announced up to" mark, plus a short, bounded stop at the next invoice boundary on quit.** Chosen (C, S). The mark makes announcement at-least-once across any interruption; the stop only makes the normal case prompt.
- Where the mark lives:
  - in `widget.json`: rejected (K1);
  - in the invoice folder's `state.json`: rejected; that changes a frozen format, and the folder may be synced;
  - **the private app folder, keyed by the invoice folder's path**: chosen (K1).

### 6.2 Menu data source (PR A)

The options were Core reading `widget.json`; the index; a derived file; and the snapshot rendered through `WidgetModel`. The last is chosen (C, K2): one decoder, one set of rules.

### 6.3 Remembering credential warnings (PR A)

The options were `widget.json`; `settings.json`; no memory (fire on the exact day); UserDefaults; and a private app-folder file keyed by the certificate's SHA-256 fingerprint. The file is chosen (C, P10, K1): a new certificate starts over with no reset code.

### 6.4 Expiry: local stop vs. attempt then explain (PR A)

- A local stop before login turns a parser bug or a wrong clock into a total outage.
- **Attempt then explain** is chosen (S). The run logs in as today, and only a login that fails after `notAfter` gets the Polish expiry reason. A nil `notAfter` never changes anything.

### 6.5 Bringing the ledger to v2 (PR B, P12)

- **(a) Append enriched duplicates.** A rollback to the installed build would double-count.
- **(b) Enrich in place with a separate cursor** (the author's first draft). Totals stay visible, but it costs more code (raw-line rewrite, a cursor) and the year floor still has to change.
- **(c) Move the v1 files aside and rebuild from the start of the previous year.** Chosen (C). It reuses the normal sync with P4's explicit rebuild start and leaves no duplicates (rollback-safe). The v1 data stays on disk as a backup. Cost: up to 17–19 metadata queries in its first run in December, and one run of "w przygotowaniu" (7.11).
- **(d) A separate counterparties file.** Two files to keep in step.

### 6.6 Aggregations and estimates (PR B)

On-demand Core queries, cached until a run finishes and loaded off the main thread (C, K3). No estimate in the snapshot (O).

## 7. Decisions

### PR 0 — safety

#### 7.1 Ledger across the year boundary (P4, ADR-0016)

- (C, S) `syncLedger` starts at the subject's checkpoint when that checkpoint is at or after `yearStart(currentYear - 1)`. Otherwise it starts at the **floor**.
- The floor is `yearStart(currentYear)` by default. `updateLedger` accepts an explicit `rebuildFrom: Int?` year, which PR B uses.
- An invoice stored between the old year's last run and Warsaw midnight is recorded by the first run of the new year.
- A checkpoint older than the previous year still restarts at the floor: a pause of more than a year starts over.
- Summary-line behaviour is unchanged.
- Supersedes ADR-0013's start rule by a new record. ADR-0013 itself is not edited.

#### 7.2 Every saved invoice is announced at least once (P1, ADR-0014)

**The mark.** `announced.json` in the private app folder holds `{"dataDir":"<absolute path of the invoice folder>","indexLines":<n>}` (compact, one newline, 0600), where `indexLines` counts the index entries already announced. It is written with `writePrivately`.

(S) **In every non-dry run that opened the store:**
1. Read the mark. If it is missing, unreadable, for another `dataDir`, or larger than the index, it is a **baseline**: nothing older is announced (no flood after installing this version, or after switching folders), and the log says `announce mark reset to <n>`. A run that finds no usable mark writes the baseline mark (the index's line count at open) immediately, before the download, so invoices saved by a run that dies lie beyond it and are announced next time.
2. Index entries beyond the mark at the start of the run are **unannounced**. They join the run's saved invoices, ahead of the new ones, for the report section, the notification and the repeated-failure rule. A run that only has unannounced entries notifies `KSeF: N nowe faktury` as usual.
3. After the report and notification step, write the mark with the index's current line count, if at least one of the two succeeded. If both the report write and the notification failed, the mark stays and the next run retries. A failed write logs `could not save the announce mark: …` and is retried by the next run, which re-announces at worst.

Announcement is at-least-once: a crash between the report and the mark repeats an announcement, and never loses one.

(S) **Quit during a run.**
- `RunOptions` gains `stopRequested: @Sendable () -> Bool`.
- `syncInvoices` checks it before each invoice download. When true, it ends the download as `.partial("Pobieranie przerwane przy zamykaniu aplikacji.")`; the checkpoint is not advanced past unprocessed invoices.
- The ledger checks it before each query and stops (log `ledger stopped: quit`).
- A run stopped by a quit during the download does not write the snapshot: a fresh `updatedAt` would make the relaunch after a reinstall wait an hour (`RunSchedule.lastRunAt`). A quit that lands during the year-summary step of an otherwise completed run still writes it, because that run is not quit-stopped. With nothing to announce, it also writes neither a report nor a notification. Otherwise the usual partial announcement applies: `KSeF: pobrano częściowo (N)` with body `Pobieranie przerwane przy zamykaniu aplikacji. Reszta przy następnym uruchomieniu.`
- The app implements `applicationShouldTerminate`:
  - with no run in progress, it terminates now;
  - otherwise it requests the stop, answers `.terminateLater`, and replies `true` when the run's task ends or after **8 seconds**, whichever comes first (the install script waits 10).
- Anything saved but not announced by then is announced by the next run (the mark).

#### 7.3 Schema evolution (P2 with P3's rule, ADR-0015)

(C, S) Rules, recorded in ADR-0015 and `AGENTS.md`:
1. **New fields.** A new field of any persisted type (`settings.json`, `identity.json`, `state.json`, `index.jsonl`, `ledger.jsonl`, `ledger-state.json`, app-folder files) is optional or has a default and decodes with `decodeIfPresent`. Fields are never removed or retyped. Existing required fields stay strict (`Settings.nip`, `environment`, `verified`; `identity.json`'s `nip`, `environment`; every field `IndexEntry` requires today).
2. **Unknown keys.** Readers ignore unknown keys, which keeps a rollback safe. A test pins this for every file.
3. **Writers keep what they cannot see.** A writer that rebuilds a file from a partial input starts from the previous value. `saveSettings` starts from `previous`, then applies the draft.
4. **Frozen shapes.** Today's real file shapes are frozen as `widget/CoreTests/Fixtures/shapes-2026-12.json`, captured once from today's writers (7.3.1). Every shape must keep loading with every later reader.
5. **Read-compatibility goldens (P3's rule).** The inherited data-format fixtures (`formats.json` `indexLines`, `stateJson`, `snapshotJson`, and the new shapes) are read-compatibility goldens. They are never edited, and readers must keep reading them. A writer may change only additively, or as an applied decision such as P14; the writer test then changes and states why. Display formats (`amounts`, `notifications`, `reportFile`, view URLs) stay byte-pinned, because the owner's existing reports and links use them.
6. **Round trips.** For `Settings`, the ledger state and the reminder and announce files, load(save(x)) == x.

**7.3.1 The shapes fixture** holds these keys, values as today's writers produce them for fixed example inputs (NIP `5265877635`, `dataDir` `/Volumes/Example/KSeF`, no personal data):

| Key | Content |
|---|---|
| `settings` | the exact text of `SettingsFile.save` |
| `identity` | `writeDataFolderMarker` |
| `state` | `Store.writeCheckpoint` |
| `ledgerLine` | ADR-0013's example line |
| `ledgerState` | with both checkpoints, `completeAt` and one `skipped` |
| `snapshot` | with invoices and a `yearSummary` |

The `index.jsonl` line is not repeated: `formats.json`'s `indexLines` already freezes it. The `Fixtures/README.md` gains a paragraph on it.

### PR A — menu parity and credential validity (F1)

#### 7.4 Credential validity (P10, ADR-0017)

- `Certificate` gains `notAfter: Date?`, parsed leniently and never checked inside `Certificate` or `loadCredentials`. It also gains `fingerprint`: the SHA-256 of the DER, lowercase hex.
- `CredentialValidity { kind: .certificate, validUntil, fingerprint }` is read from the stored certificate **without the password**.
- `daysLeft` counts Europe/Warsaw calendar days from today's date to the expiry date. `expired` means now ≥ `validUntil`.
- `D` is `DD.MM.YYYY HH:mm` in Warsaw time.

Pinned copy (`N` = `daysLeft`):

| Where | N > 30 | 2 ≤ N ≤ 30 | N = 1 | N = 0, not expired | expired |
|---|---|---|---|---|---|
| Menu issue line (live) | — | `Certyfikat KSeF wygasa za N dni (D)` | `Certyfikat KSeF wygasa jutro (D)` | `Certyfikat KSeF wygasa dziś (D)` | `Certyfikat KSeF wygasł D` |
| Settings window line (live) | `Ważny do D` (secondary) | `Ważny do D — wygasa za N dni. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.` (orange) | the same with `— wygasa jutro.` | the same with `— wygasa dziś.` | `Wygasł D — pobieranie nie działa. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.` (red) |
| Snapshot `credentialNotice` → widget | absent | `Certyfikat KSeF wygasa D — wybierz nowy w Ustawieniach.` | same | same | `Certyfikat KSeF wygasł D — wybierz nowy w Ustawieniach.` |

- The settings line is also shown for a newly chosen file before **Zapisz**.
- The snapshot notice uses the date because it is frozen when written. It is refreshed at the next run.

**Notifications.** Title `KSeF: certyfikat wkrótce wygaśnie`, body `<menu line>. Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach aplikacji.`
- The thresholds are 30, 7 and 1 days, with at most one notification per check: the due threshold is the smallest of 1, 7, 30 that is ≥ N.
- The record is `credential-reminder.json` in the app folder: `{"fingerprint":"<hex>","threshold":<1|7|30>}`, 0600, written only after the post succeeded. A failed post logs and retries next run.
- A missing or unreadable record, or another fingerprint, counts as empty.
- The reminder runs in `AppModel.fetch` after `run()` or a setup failure, never in a connection check. It is a Core function with injected `notify` and `log`.

**After expiry.** When `authenticate` throws and now ≥ `notAfter`, the run logs `login failed with an expired certificate: <original>` and fails with `Certyfikat KSeF wygasł D. Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach.` (a `KsefError`, so the failure key is stable and the existing once-a-day rule applies). A login that succeeds after `notAfter` continues.

#### 7.5 Snapshot changes (P14, K1, ADR-0017)

- **Invoices.** Snapshot invoices gain an optional `sellerNip`, after `seller`. Their `seller` is written through `displayText(_, limit: 200)` (7.6).
- **Credential notice.** The snapshot gains an optional `credentialNotice` string, after `yearSummary`, omitted when nil. `run()` writes it from N ≤ 30, including after expiry. `reportSetupFailure` writes none.
- **Old snapshots.** A snapshot without these fields decodes as before, and the installed widget ignores them.
- **Golden.** The frozen golden's writer test now expects the first seller sanitised (5.5); the golden still decodes (7.7).
- **Permissions (K1).** `writeSnapshot` creates its folder 0700 and the file 0600. The sandboxed widget runs as the same user. Whether its read exception still reads a 0600 file is **UNCONFIRMED**: an owner check, with `SnapshotProbe`.

#### 7.6 Display text (P14)

`Shared/DisplayText.swift` is compiled into `KsefCore`, the app, the extension and the test bundles: one implementation. It defines `displayText(_ raw: String, limit: Int) -> String`:
1. every scalar of category Cc, Zl or Zp (controls, U+2028 and U+2029) becomes a space;
2. U+061C, U+200E, U+200F, U+202A–U+202E and U+2066–U+2069 are removed;
3. the result is trimmed;
4. if longer than `limit` `Character`s, it is cut to `limit - 1` plus `…`.

It is used:
- where the snapshot is written (seller);
- in `WidgetModel` rows (the seller of old snapshots);
- in the menu (limit 40);
- for counterparty names in the PR B window.

Inside a single plain menu title, the sanitised seller is wrapped in U+2068 … U+2069.

Notifications and the Markdown report keep their byte-pinned formats in PR A. Applying the rule there is a follow-up (`formats.json` `notifications`).

#### 7.7 Snapshot contract cross-test (P6)

- `KsefCoreTests` also compiles `Shared/Snapshot.swift` (with `DisplayText.swift`). A test decodes the real `writeSnapshot` output, with and without the new fields, and the frozen `snapshotJson`, using the widget's `SnapshotFile.decode`.
- The app compiles `Shared`.
- `AGENTS.md`'s rule becomes: logic the widget or the menu renders lives in `Shared/`, tested in `KsefWidgetTests` (and the contract in `KsefCoreTests`); all other logic lives in `KsefCore`.

#### 7.8 One health model (P10)

`Shared/Health.swift` defines:
- `health(_ snapshot: Result<Snapshot, SnapshotLoadError>, facts: HealthFacts?, now: Date) -> [HealthIssue]`;
- `HealthIssue { kind, text, severity: .error | .warning }`.

The widget passes `facts: nil`. The app passes the gate's start, the notification authorization and alert style, the login-item status and the live credential validity. The issues come in this order:

| # | Kind | Text | Severity | In the widget |
|---|---|---|---|---|
| 1 | unreadable snapshot | `Nie można odczytać danych widżetu: <message>` | error | yes |
| 2 | stale (≥ 3 h) | `Dane nieaktualne — ostatnia aktualizacja DD.MM HH:mm` | error | yes |
| 3 | run stuck (gate held > 15 min) | `Pobieranie trwa od HH:mm — jeśli widać okno Pęku kluczy, potwierdź je.` | error | no |
| 4 | failed | `Błąd pobierania: <reason>` | error | yes |
| 5 | credential expired | menu line | error | via `credentialNotice` |
| 6 | partial | `Pobrano częściowo — reszta przy następnym uruchomieniu.` | warning | yes |
| 7 | credential expiring (≤ 30 days) | menu line in the app; `credentialNotice` in the widget | warning | yes |
| 8 | notifications off | `Powiadomienia są wyłączone — włącz je w Ustawieniach systemowych` | error | no |
| 9 | alert style none | `Powiadomienia KSeF nie pojawiają się na ekranie — w Ustawieniach systemowych › Powiadomienia › KSeF wybierz styl „Banery” lub „Alerty”.` | warning | no |
| 10 | login item off | `KSeF nie uruchomi się po zalogowaniu — włącz to w Ustawieniach…` | warning | no |
| 10 | login item needs approval | `Zatwierdź KSeF w Ustawieniach systemowych › Ogólne › Rzeczy otwierane podczas logowania.` | warning | no |

A missing snapshot is not an issue in the app: the status line says `Jeszcze nie pobierano`. The widget keeps its missing-data banner.

How each surface renders the issues:
- **Widget banner:** the first issue, with tone error → red, warning → orange.
- **Icon:** the warning symbol when any issue is an error. It is re-checked on a 60-second timer as well as on events.
- **Menu:** every issue, in order, as lines under the status line, except `failed` and `partial` while the status line already shows the outcome (`Ostatnio … — …`).

The credential-expiring line opens **Ustawienia…**. The alert-style and login-item facts are read on every menu open and every timer tick.

#### 7.9 Shell decisions in Core and the gate (P7, P9)

- **Into Core, with tests:** `SettingsState` (missing, broken, ready); `shouldFetch(state:lastRunAt:now:)` (the tick decision); `menuStatus(state:gateRunning:snapshot:)`, returning the status-line state, `canFetch`, `configured` and `statusLineShowsOutcome`. The app only wires them.
- **Gate start time.** `RunGate` records `startedAt`, which feeds "run stuck".
- **No unattended Keychain access at all.** Scheduled and wake ticks never call the Keychain. They use the in-memory password cache only, and an empty cache fails the run as a setup failure with `Pęk kluczy wymaga potwierdzenia — wybierz „Pobierz teraz” w menu KSeF.` That failure is reported, notified once a day and shown as failed.
  - The cache is filled by launch, **Pobierz teraz**, **Zapisz** and **Sprawdź połączenie**, which may prompt.
  - A non-interactive Keychain flag was considered and rejected. `kSecUseAuthenticationUIFail` is deprecated, so a warning would fail the build, and its replacement needs LocalAuthentication, which `KsefCore` may not import. Neither is documented to suppress the login keychain's access dialog.
  - With ad hoc signing (D1) the prompt follows every rebuild, so this matters every time the owner installs.
- **Password cache.** A `PasswordCache` (Core) with a generation counter: `forget()` increments it, and a read started under an older generation is not cached. This closes the launch-read race.
- **Notification authorization** in **Zapisz** is requested after the gate is released.

#### 7.10 Build identity, install and CI (P15, P7)

- **Build stamp.** The app's Info.plist gets the key `KSeFBuild` = `$(KSEF_BUILD)` (default `dev`). `scripts/build-app.sh` passes `KSEF_BUILD=$(git describe --always --dirty)` and `CURRENT_PROJECT_VERSION=$(git rev-list --count HEAD)`. The menu's last disabled line and the settings window footer read `Wersja 1.0 (<KSeFBuild>)`.
- **Exact entitlements.** The build script asserts them: the app has none; the extension's set equals `widget/Extension/Extension.entitlements`, compared as normalised plists.
- **Previous bundle.** `install_app` keeps the previous bundle as `~/Applications/KSeF-previous.zip` (`ditto -c -k --keepParent`) before replacing it.
- **CI:**
  - selects the newest non-beta Xcode 27;
  - sets `TEST_RUNNER_WIDGET_RENDER_DIR` and `TEST_RUNNER_SETTINGS_RENDER_DIR`;
  - uploads the PNGs with `actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9` (v7.0.2), `if: always()`;
  - fails when any test is skipped except `KeychainAdapterTests`.

#### 7.11 Menu

The order, top to bottom:
1. the status line;
2. the health issue lines (7.8);
3. the year summary line, verbatim (⚠ image when it is a warning);
4. separator;
5. the invoice rows, all of them (up to 8). Each title is `\u{2068}<seller>\u{2069} · NIP <nip> — <amount> — <DD.MM>`, with the NIP part only when `sellerNip` is present and the seller is not already `NIP …`. A row is enabled only with an allow-listed URL and opens it through the widget-click path;
6. `Brak zapisanych faktur.` when `WidgetModel` says so;
7. separator, then **Pobierz teraz**, **Podsumowanie…** (PR B), **Ustawienia…**, **Otwórz folder faktur**;
8. separator, then `Wersja 1.0 (<build>)` (disabled) and **Zakończ**.

Items 4–6 are omitted when there are no rows and no empty text. Titles are plain `NSMenuItem.title`, never `attributedTitle`. The builder is `Shared/MenuModel.swift`, tested in `KsefWidgetTests`.

### PR B — months and estimates (F2)

#### 7.11.1 Amendments from the PR A reviews (2026-12-17)

These replace the wording above where they differ.
- **Display text (7.6).** Line and paragraph separators also become spaces. A result with no visible scalar (default-ignorable code points and U+2800 count as invisible) is the empty string, and at most `limit * 4` scalars are kept before the `Character` cut. A seller whose sanitised name is empty is shown as `NIP <nip>` (`Sprzedawca bez nazwy` without a NIP). The failure reason in the menu's status line and in the banner, and the amount in a menu row, go through `displayText` too.
- **Setup failures (7.5).** `reportSetupFailure` carries the previous snapshot's invoices and year summary over, and the day's saved count when the day is the same. The credential notice and the expired flag are computed from the stored certificate, as in a run.
- **Expired credential in the widget (7.5, 7.8).** The snapshot gains an optional `credentialExpired` (written as `true` after `credentialNotice`, only when expired). Without live facts, a notice with that flag is `credentialExpired`, an error, ordered before `partial`.
- **Failure banner (7.8).** A failure whose reason has no visible text shows `Błąd pobierania` without the colon.
- **Triggers (7.9).** A damaged `settings.json` follows the hourly due rule, so the failure is reported. The launch run is unattended: the launch read fills the cache, and a declined read is not asked again. After a failed **Zapisz** that included credentials, the cache is refilled from the Keychain.
- **Run order (6.2).** `run()` opens the store and collects unannounced entries before it loads the credentials.

#### 7.12 Settings (P2 pattern)

- `settings.json` gains `vatPeriod` (`monthly`|`quarterly`) and `ryczaltRatePermille` (1…1000), both optional, decoded with `decodeIfPresent`, and written after `verified` only when set. `saveSettings` keeps them via 7.3.
- Settings window rows:
  - `Rozliczenie VAT` (`Miesięcznie` / `Kwartalnie`);
  - `Stawka ryczałtu (%)`: accepts `12`, `8,5`, `8.5`, `12 %`, empty; at most one decimal; 0,1–100. The error is `Stawka ryczałtu: wpisz liczbę od 0,1 do 100, np. 12 lub 8,5.` The caption is `Do szacunku w oknie Podsumowanie. Przy kilku stawkach wpisz główną — wynik będzie przybliżony.`
- **Assumption:** the ryczałt estimate uses the VAT period. T7 says the two periods are separate choices; this is an owner question (11).
#### 7.12.1 Excluding purchase invoices from the estimates (D3)

Anyone can invoice this NIP, so a purchase total includes unsolicited claims. The owner may exclude individual purchase invoices from the tax estimates.

- **Storage.** `estimate-exclusions.json` in the private app folder: `{"excluded":["<ksefNumber>", …]}` (compact, sorted, 0600, `writePrivately`).
  - It is keyed by KSeF number, which embeds the seller's NIP and is unique across KSeF.
  - It lives outside the invoice folder, so it survives a ledger rebuild and the v1→v2 rename.
  - A missing file means nothing is excluded. An unreadable file means nothing is excluded, plus the window notice `Nie można odczytać listy pominiętych faktur — szacunek liczy wszystkie.` (orange); it is rewritten at the next toggle.
- **Who can be excluded.** Only `Subject2` (purchase) KSeF numbers that match the KSeF-number pattern can be added. A toggle on a sales invoice is not offered.
- **Effect: only the estimates.** An excluded invoice leaves the VAT estimate's input VAT (B) for its period. It cannot affect the ryczałt estimate, which is computed from sales only.
  - It never affects the downloaded files, `index.jsonl`, the notifications, the report, the year summary line (widget and menu), the month table or the top lists.
  - Call (S): those show what KSeF holds, and the month table must keep matching the owner's KSeF records. A per-row mark is enough there.
- **Display:**
  - in the expanded supplier rows (7.14.2), each purchase invoice has a checkbox `Pomiń w szacunku`, and an excluded invoice is shown struck through;
  - each estimate card adds the note `Pominięte przez Ciebie: <n> <faktura|faktury|faktur> zakupu — VAT naliczony <V> nie jest wliczony.` when n > 0 in that period;
  - the month table's `VAT naliczony` cell keeps the full value, with a `*` and the caption line `* zawiera faktury pominięte w szacunku.` when the month has an excluded invoice.
- **Changes.** A toggle writes the file, then invalidates the summary cache. No run is involved. The toggle is a Core function, `setEstimateExclusion(_:excluded:url:)`; the view only calls it.

#### 7.13 Ledger v2 and `formatVersion` (P12, P3, P5, P13; ADR-0018)

**Lines.** New lines gain these keys after `vatAmount`, the last two omitted when null:
- `permanentStorageDate`;
- `invoiceNumber`;
- `invoiceHash` (needed to download and verify sales XML, 7.13.1, and to build KSeF links);
- `counterpartyType`: `Nip` for purchases, the buyer identifier's `type` verbatim for sales;
- `counterpartyId`;
- `counterpartyName`.

`InvoiceMetadata.buyer` is decoded leniently: malformed → nil, and the line then has no counterparty keys.

**Folder format version.** `identity.json` gains `"formatVersion": 2` (missing means 1). A folder whose version is greater than 2 is refused before anything is read: `Folder faktur zapisała nowsza wersja aplikacji (format N) — zaktualizuj aplikację.`

**Upgrade.** It runs at the ledger step: only in a non-dry run whose purchase download completed, never after a failed login, and never in **Sprawdź połączenie**. On the first such run with a folder at version 1 that has `ledger.jsonl` or `ledger-state.json`:
1. rename them to `ledger-v1.jsonl` and `ledger-state-v1.json` (adding `-2`, `-3` … when those names exist);
2. write a new `ledger-state.json` holding only `"since": currentYear - 1`, **before** any query;
3. write `identity.json` with `formatVersion` 2;
4. sync.

**The floor is durable.** For every run, the floor of a subject without a usable checkpoint is `yearStart(since)` (P4's `floorYear`). A rate-limited upgrade run therefore resumes the previous year for both subjects in later runs, including a subject that got no checkpoint. A new folder gets version 2 at adoption and `since` = the current year.

**Cost of the rebuild's first run** (one download query, then windows per side):

| When | Queries |
|---|---|
| to 21 December 2026 | 1 + 8 + 8 = **17** |
| 22–31 December | **19** |
| January 2027 | 1 + 5 + 5 = **11** |

Many **Pobierz teraz** presses in the same hour push the rest into the next hour. Until both sides complete once, the summary line is `… · podsumowanie w przygotowaniu`.

**Rollback.** The installed build reads v2 lines (unknown keys ignored, no duplicates) and ignores `formatVersion`. It rewrites `ledger-state.json` without `since`, so the previous year is then hidden until the next rebuild. Acceptable.

**Dedupe on read (P5).** `Ledger.open` and `readIndex` keep the first line per (subject, KSeF number), and per KSeF number for the index. Each dropped duplicate is logged once per run, and its count reaches the window's notice. There is no lock now. If one is ever needed, it is `flock` on a file in the private app folder, never in the invoice folder.

**Torn last line (P13).**
- A final line without a terminating newline that does not decode is truncated away by the run's loaders (`readIndex`, `Ledger.open` for writing), with the log line `dropped a torn last line of <file>`. The report's next section says `Usunięto uszkodzoną ostatnią linię pliku <file>.` (K4).
- A bad line anywhere else still stops loudly.
- The window's loader is read-only: it skips such a line and never writes.

#### 7.13.1 Sales invoice XML (D2, ADR-0019)

This supersedes ADR-0013's "sales as summary data only". The XML of every sales invoice in the ledger is stored too, so a client row can open it: through the KSeF link now, and in F3's viewer later.

- **Where.**
  - `sales/YYYY/MM/<ksefNumber>.xml` in the same invoice folder, under the same `identity.json`, with the bytes exactly as KSeF returned them. The year and month come from `issueDate`.
  - `sales-index.jsonl`, append-only. Keys in order: `ksefNumber`, `invoiceNumber`, `issueDate`, `buyerType`, `buyerId` (omitted when null), `buyerName` (omitted when null), `grossAmount`, `currency`, `permanentStorageDate`, `invoiceHash`, `file`, `savedAt`.
  - Purchases' `invoices/`, `index.jsonl` and `state.json` are untouched.
  - Dedupe on read and write by KSeF number (P5). A torn last line is handled as for `index.jsonl` (P13).
- **What is downloaded.** Every `Subject1` ledger line with no `sales-index.jsonl` entry, oldest `permanentStorageDate` first. This needs **no extra metadata query**: the ledger already lists sales, and the v2 line carries the hash. The bytes are verified against `invoiceHash`.
  - A mismatch stops the sales step for this run. It logs `sales download stopped: <reason>` and is shown in the Podsumowanie window (`Nie pobrano faktur sprzedaży: <reason>`, orange) and in the health issues as a warning, never only in the log (K4). It is retried next run.
- **Nothing announced.** No notification, no report entry, no widget or menu row for sales invoices. A sales failure never changes the run's status.
- **Sharing the downloads budget.**
  - KSeF allows 64 single-invoice downloads per hour; the app keeps a cap of 60 per rolling hour (`maxDownloadsPerHour`), now counted over `index.jsonl` **and** `sales-index.jsonl`.
  - The sales step runs last in a run: after the purchase download, the purchase announcement and the ledger. It runs only when the purchase download completed.
  - Each ledger line's KSeF number and issue date are checked against `ksefNumberPattern` and `issueDatePattern` before they become a file path or a download URL; a line that fails is skipped and logged.
  - It downloads only while the rolling-hour count of all downloads (purchases and sales) is below 30 (`salesDownloadCeiling`).
  - So purchases always have at least 30 downloads in any rolling hour, and the sales step never delays a purchase notification (it comes after it).
  - A purchase burst of more than 30 in an hour that also had sales downloads is cut at the cap, then continues next hour as today (accepted: far above this owner's volume).
  - The 4-second spacing between downloads applies.
  - A quit request stops the sales step at the next invoice (P1).
- **First backfill.** All sales lines since `since` (the previous year's 1 January), at most 30 per hour and 0 metadata queries. For a sole proprietor with about 10–60 sales a year, that is 1–4 hourly runs.
- **Opening.** Until F3, a client's invoice row opens `invoiceViewUrl(environment, sellerNip: <owner NIP>, issueDate:, invoiceHash:)` through the allow-list. F3 opens the stored XML.

**Totals.** `Totals` (grosze per currency) and one formatter replace the fused logic of `yearSummary`. The summary line's text is unchanged. Aggregation is by counterparty identifier, never by name.

#### 7.14 The Podsumowanie window (P8, K3)

- **App state (P8).** An `@Observable` app state holds the run phase, `startedAt`, the issues and a run-finished counter. One window presenter shows the settings and summary windows. A main menu with **Zamknij okno** (⌘W) is added next to the existing Edit menu. Views live in `App/Views/`, compiled into the app and into `KsefAppTests`.
- **Loading (K3).** `loadSummary(settings:now:)` (Core) runs off the main thread. It runs the read-only identity check first, then the lenient loader. Its result is cached in the app state until the run-finished counter changes.
- **Content:** as pinned in 7.14.1–7.14.3. F2 shows the ledger's freshness (`completeAt`) and the skipped count (C).

**7.14.1 Notices**

| State | Text | Tone |
|---|---|---|
| unavailable | `Podsumowanie niedostępne: <message>` | red |
| pending | `Podsumowanie w przygotowaniu — pierwsze pobranie z KSeF jeszcze się nie zakończyło.` | orange |
| otherwise | `Stan na DD.MM HH:mm` | secondary |
| skipped invoices | `Pominięte faktury z nieprawidłowymi metadanymi: N (nie są wliczone).` | orange |
| duplicates dropped | `Pominięte powtórzone wpisy w pliku ledger.jsonl: N.` | orange |
| during a run | `Trwa pobieranie — podsumowanie odświeży się po jego zakończeniu.` | — |

**7.14.2 Years, month table and top lists**
- **Years:** the current year, plus the previous one when `since` ≤ it, chosen with a segmented picker.
- **Month table:**
  - rows `Styczeń` … `Grudzień`, up to the current month for the current year, then `Razem`;
  - columns `Miesiąc`, `Wydatki netto`, `Przychody netto`, `VAT naliczony`, `VAT należny`, `Różnica`;
  - net cells show the PLN sum plus a line `+ <amount> <CODE>` per other non-zero currency;
  - VAT includes every currency;
  - `Różnica` = output − input;
  - caption: `Netto w złotych; kwoty w innych walutach pod kwotą w złotych, bez przeliczania. VAT w złotych dla wszystkich faktur. Różnica = VAT należny − VAT naliczony.`
- **Top lists:** `Najwięksi dostawcy` and `Najwięksi klienci`, top 5 by PLN net, then by label.
  - Grouped by `counterpartyType` + `counterpartyId`. Null id or `None` forms one group, `Nabywcy bez identyfikatora`; no counterparty forms `Kontrahent nieznany`.
  - Each row shows the label (the last non-empty name; else `NIP <id>`, `VAT UE <id>` or `Identyfikator <id>`) with the identifier beside it (`· NIP 1111111111`, `· VAT UE …`, P14), the amount (`formatTotals`) and the count (`1 faktura`, `2 faktury`, `5 faktur`).
  - `Brak faktur.` when empty.
  - Each party row expands (a disclosure) into its invoices of the year, newest first: `DD.MM.YYYY · <invoiceNumber> · <net amount> <CODE>`, plus `Kor` or `Zal` etc. when the type is not `Vat`.
    - Each invoice opens its KSeF link through the allow-list. For purchases the seller's NIP comes from the line; for sales the owner's NIP from the settings (7.13.1, D2).
    - Purchase invoices carry the `Pomiń w szacunku` checkbox (7.12.1, D3).
    - Lines without `invoiceHash` (impossible after the v2 rebuild, but tolerated) have no link.

**7.14.3 Estimates** (above the year section, under the heading `Szacunek podatków`)
- **Cards:** the current and the previous period, monthly or quarterly. Titles are `Grudzień 2026 (okres trwa)`, `Listopad 2026`, `IV kwartał 2026 (okres trwa)` and so on.
- **VAT line:** `VAT należny <A> − VAT naliczony <B> = do zapłaty <A−B>`, or `= nadwyżka naliczonego <B−A>`. A and B include every currency (`vatAmount` is in PLN).
- **Ryczałt line:** `Ryczałt <r>%: przychód netto <P> × <r>% = <T>`, where P is the PLN net of sales only and T = max(0, P × permille / 1000), rounded half away from zero to grosze. Without a rate: `Ryczałt: ustaw stawkę w Ustawieniach, aby zobaczyć szacunek.`
- **Notes:**
  - `Pominięte w ryczałcie: <n> <faktura|faktury|faktur> w innych walutach (<sums joined by " + ">)`;
  - `W tym okresie są faktury zaliczkowe lub rozliczeniowe (<n>) — kwoty mogą być policzone podwójnie.` (`Zal`, `Roz`, `KorZal`, `KorRoz`);
  - `Pominięte przez Ciebie: <n> <faktura|faktury|faktur> zakupu — VAT naliczony <V> nie jest wliczony.` (7.12.1).
- **Before coverage:** `Brak danych za ten okres: podsumowanie obejmuje faktury od 1 stycznia <since>.`
- **Invoice types:** all types count as reported, with their sign. `Zal`/`Roz` are flagged; PEF, FA_RR and `Upr` semantics are **UNCONFIRMED**.
- **Disclaimer**, pinned:

> To szacunek, nie rozliczenie podatkowe. Liczony tylko z faktur w KSeF, według miesiąca wystawienia faktury — VAT i przychód mogą należeć do innego miesiąca (np. gdy fakturę wystawiasz po wykonaniu usługi), a VAT naliczony można odliczyć także później. Nie uwzględnia sprzedaży zaewidencjonowanej tylko na kasie fiskalnej, zakupów spoza KSeF (np. z zagranicy), ograniczeń w odliczaniu VAT (np. 50% przy samochodach), składek ZUS i zdrowotnej ani innych odliczeń. VAT obejmuje faktury w walutach obcych (KSeF podaje VAT w złotych); ryczałt liczony jest tylko z faktur w złotych. Ryczałt liczony za ten sam okres co VAT i według jednej stawki — przy kilku stawkach to przybliżenie. Sprawdź kwoty w swojej ewidencji lub u księgowej.

### 7.15 Room for F3, a packaged release and multi-NIP

- F3: one window presenter (P8) and `App/Views/` take a viewer window; the ledger lines now carry `permanentStorageDate` and the KSeF number.
- A packaged release and multi-NIP: the announce mark is keyed by folder path, the reminder by certificate fingerprint, and `formatVersion` guards folder formats.

### 7.16 ADRs

| ADR | PR | Decision |
|---|---|---|
| ADR-0014 | PR 0 | Every saved invoice is announced at least once: the announce mark, and the bounded stop on quit |
| ADR-0015 | PR 0 | Schema evolution: additive optional fields, readers ignore unknown keys, writers keep what they cannot see, read-compatibility goldens |
| ADR-0016 | PR 0 | The ledger resumes across the year boundary; explicit rebuild start (supersedes ADR-0013's start rule) |
| ADR-0017 | PR A | Credential validity: reminders keyed by certificate fingerprint in the app folder, the optional `credentialNotice` and `sellerNip` snapshot fields, sanitised snapshot text, the cause named after a failed login |
| ADR-0018 | PR B | Ledger v2 lines, `formatVersion` in `identity.json`, the rebuild from the previous year, dedupe on read, torn-line truncation (amends ADR-0013's line format and append-only rule) |
| ADR-0019 | PR B | Sales invoice XML is stored too (`sales/`, `sales-index.jsonl`), never announced, within a sales ceiling of the shared download cap (supersedes ADR-0013's "sales as summary only") |

ADR-0013's file stays untouched. Only its index row's status names the records that supersede or amend it (orchestrator's instruction).

No ADR for UI or for the exclusion list: a private, optional file affecting only an estimate.

### 7.15 Amendments from the PR B reviews (2026-12-17)

These win over the text above where they differ.

- **Announce mark.** It counts complete raw lines of `index.jsonl`, duplicates included, a cut torn tail excluded.
- **Rebuild rule.** As amended in ADR-0018: also a folder without `identity.json` but with ledger files, and a version-2 folder whose `ledger-state.json` lost `since`. An interrupted upgrade (version 1, no ledger files, a `ledger-v1*` backup) still starts from the previous year. `ledger-state.json` is moved aside before `ledger.jsonl`, and a version-2 folder is marked version 1 first, so a stop between the steps is finished by the next run.
- **Appends** start on their own line when the file does not end with a newline.
- **Run order.** Purchases, announcement, ledger, snapshot (the widget is reloaded right then), sales XML.
- **Sales XML.** The skip rule (invoices that failed before are tried after the others), the quiet stop on a rate limit and the cap of 30 with an unreadable sales index are in ADR-0019's amendment. Download counts ignore index lines dated in the future.
- **Top lists.** After the five largest parties one more row, `Pozostali dostawcy` or `Pozostali klienci`, holds every other invoice of the year, so each purchase can be left out of the estimate. No party is dropped for a zero total. Ties end with the party's identifier.
- **Party labels.** A name with nothing visible falls back to the identifier label, which is then shown once.
- **Invoice rows.** The amount is its own column. A row links to KSeF only when its issue date and hash have the expected shape. A currency that is not three capital letters is shown as `?`.
- **Sums.** An overflowing sum makes the summary unavailable (`Uszkodzony plik ledger.jsonl`), never a crash.
- **Ledger step.** A ledger step that stops on an error other than a rate limit is a health warning and an orange notice in the window: `Podsumowanie nie zostało zaktualizowane: <reason>`. It is kept in memory, like the sales problem, and cleared only when a ledger step completes. When the access token is about to expire, the purchase step ends the download as partial (`Token dostępu wkrótce wygaśnie.`, announced) and the sales step stops without a log line or a problem; the ledger step sends the first query of each subject whatever the token's remaining time, then stops quietly (log line `ledger stopped: token expires soon`, no problem) and resumes in the next run. A token that has really expired by a subject's first query answers 401 there, which is an error stop and shows the warning until a later ledger step completes (normally the next hourly run).
- **Exclusions.** A failed write shows `Nie udało się zapisać zmiany „Pomiń w szacunku”: <reason>` in the window.
- **Accepted limits.** The invoice folder is trusted against other local software (symlinks inside it are followed). A `since` edited by hand fetches nothing (the ledger resumes from its checkpoint) and only changes which years the summary claims to cover. The sales problem is not persisted. The first-query exemption does not cover a window's later pages (more than 250 invoices on one side in a 90-day window, or a truncated result), so under a clock minutes ahead of KSeF's such a window cannot finish; unlikely at a sole proprietor's volumes.

## 8. Risks

- **P1:** the at-least-once rule can repeat an announcement after a crash at the exact wrong moment. The 8-second quit bound can cut a long rate-limit wait; the mark covers it.
- **P2:** a future field that is forgotten as optional is caught only by the shape and round-trip tests that PR 0 adds.
- **PR A:**
  - expiry wording depends on the clock and on `notAfter` parsing;
  - KSeF's own answer is UNCONFIRMED;
  - after every ad-hoc rebuild, scheduled runs fail with the Keychain message until the owner opens the app or presses **Pobierz teraz** (by design);
  - a 0600 snapshot read by the sandboxed widget is UNCONFIRMED;
  - the medium widget shows one row while a credential banner and a footer both show.
- **PR B:**
  - the rebuild costs 17–19 queries in its December run, and shows `w przygotowaniu` for that run;
  - the estimates are approximations (5.4, 7.14.3);
  - sales downloads share KSeF's 64-per-hour limit. The ceiling of 30 leaves purchases at least 30 per rolling hour; a larger purchase burst waits an hour, as today.
- **Builds:** one app build per PR registers a second copy with macOS.

## 9. Left to the builder

Private helper names; test order; log wording beyond what is pinned; SwiftUI spacing within the pinned structure.

## 10. Only the owner can verify

**PR 0** (install before 31 December):
1. The first run after installing announces nothing old (`announce mark reset` in the log) and behaves as before.
2. Quitting during **Pobierz teraz** quits within about 8 seconds. Invoices saved before the quit are announced then, or by the next run.
3. On 1 January, the first run records invoices stored late on 31 December (the year summary for the old year then matches their records).
3a. After the ad-hoc install, the first launch asks for the Keychain once, as after every rebuild (D1).

**PR A:**
4. The menu shows the summary line, the health lines and up to 8 invoices with their NIPs. Clicks open the KSeF pages.
5. The settings window shows `Ważny do <date>`. The 30-day notification arrives once when due.
6. The widget still reads its 0600 snapshot (or `SnapshotProbe` prints `OK`).
7. After a rebuild, a scheduled run does not show a Keychain prompt. It either runs or fails with the pinned Keychain message.
8. `Wersja 1.0 (<build>)` matches the commit they installed. `~/Applications/KSeF-previous.zip` exists after the install.

**PR B:**
9. The upgrade run renames the v1 ledger files and rebuilds 2025–2026 (up to 19 queries). The summary line returns after it.
10. The month table matches their records, and the top lists name their real counterparties with identifiers.
11. With their period and rate set, the estimates are plausible for a closed period.
12. Sales XML appears under `sales/` within a few hourly runs, with no notification or report line for it. Purchase notifications are never late. A client's invoice opens its KSeF page.
13. Excluding a purchase invoice changes only the estimate card (with its note), and survives a later run.

## 11. Questions only the owner can answer

1. Do they settle VAT monthly or quarterly, and ryczałt monthly or quarterly? If they differ, ryczałt needs its own period setting.
2. Which ryczałt rate or rates apply?
3. Do they issue invoices after the month of the service?
4. Do they have foreign-currency sales (left out of ryczałt today)?
5. Run the 2-minute delivery check for P11 (the dead-man notification), when asked.

The review's three open decisions are answered (D, 5.5).
