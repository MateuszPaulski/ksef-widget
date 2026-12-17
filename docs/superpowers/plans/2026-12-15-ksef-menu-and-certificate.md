# KSeF Menu Parity and Credential Validity Implementation Plan (PR A, F1)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:**
- The menu-bar menu shows what the widget shows: the year summary and the latest invoices with their NIPs and KSeF links.
- One health model drives the icon, the menu and the widget banner, and includes the credential's validity:
  - notifications at 30, 7 and 1 days;
  - a visible state from 30 days down;
  - a failure that names an expired certificate.
- The shell's decisions are tested in Core.
- No unattended run raises a Keychain prompt.
- The build can be identified, its entitlements are asserted exactly, and CI lays out every view.

**Architecture:**
- **Display text (P14).** `Shared/DisplayText.swift` is compiled into `KsefCore`, the app, the extension and the tests, so one function makes every sink safe. It is applied where the snapshot is written.
- **Snapshot contract (P6).** The snapshot gains optional `sellerNip` and `credentialNotice`, and its writer and decoder are cross-tested.
- **Health (P10).** A pure health model in `Shared/` orders the issues that the widget, the menu and the icon render. The menu model (also `Shared/`) reuses `WidgetModel` (K2).
- **Core.** Credential validity, the reminder, the tick decision, the menu status, the password cache and the "unattended runs never read the Keychain" rule live in `KsefCore`, test-first (P7, P9).
- **Build identity and CI (P15, P7).** Build scripts and CI close the change, with one app build.

**Tech Stack:** Swift 6 (language mode 6.0), Xcode `xcodebuild`, XcodeGen, XCTest, Foundation, Security, CryptoKit, AppKit, SwiftUI, WidgetKit, UserNotifications, ServiceManagement; zsh; GitHub Actions; macOS 14.0 on Apple Silicon.

**Spec:** `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md`. Read sections 1–6 and 7.4–7.11 first. ADR-0017 (this PR); ADR-0006, ADR-0011 and ADR-0015 (schema rules from PR 0).

**Prerequisite:** PR 0 (`docs/superpowers/plans/2026-12-15-ksef-safety-foundation.md`) is merged into this branch's base. `KsefAppTests` already compiles `App/` except `main.swift`.

## Global Constraints

**Safety — the owner's app is installed, configured and running with real credentials and real invoice data (orchestrator's hard rules, also in `AGENTS.md`):**
- **Never read, list or touch:**
  - `~/Applications/KSeF.app`, `~/Applications/KSeF-previous.zip`;
  - `~/Library/Application Support/local.ksef-daily-fetch.KsefWidget/`;
  - `~/Library/Application Support/ksef-daily-fetch/`;
  - the owner's invoice folder (default `~/Documents/KSeF`);
  - `~/.config/ksef-daily-fetch/`;
  - the Keychain: never run `security`, never instantiate `KeychainSecretStore` (it is compiled, never called, in tests), never set `KSEF_KEYCHAIN_TEST`;
  - `config.json` in the main checkout.

  Work only in the worktree and on the branch the orchestrator gives you for PR A.
- **Never launch, quit, kill or signal the app.** Never run `open`, `pkill`, `killall`, `osascript`, `launchctl`, or `scripts/build-app.sh --install`. Never pass a signing identity or `DEVELOPMENT_TEAM`. Never show a real notification.
  - The owner installs ad hoc and has no signing identity of their own (spec 5.5, D1). The script's optional identity branch stays untouched and is never executed by agents. Task 9's checks run after it too, so keep them valid for any signature (they compare entitlements and flags, not identities).
  - With ad hoc, the Keychain asks again after every rebuild. Task 6 (no prompt in unattended runs) and the run-stuck issue (Task 5) are therefore essential, not optional.
- **Building.** The test bundles may be built and run freely. **Build the app exactly once**, in Task 10 Step 5, with `scripts/build-app.sh` and no arguments. Never build `-scheme KsefWidget` or `-scheme SnapshotProbe` elsewhere.
- **Network.**
  - KSeF: only `https://api-test.ksef.mf.gov.pl/v2`, only from `KsefE2ETests`, never between 16:00 and 18:00 Europe/Warsaw (check `TZ=Europe/Warsaw date`), never DEMO or PROD. This plan runs only `AuthE2ETests`, once (Task 10).
  - GitHub (Task 9): only to read the action release (`gh api`), never to push.
- **After Task 10's build:** `pluginkit -m -v -p com.apple.widgetkit-extension | grep -c "/widget/build/"` must print `0`, after first checking that `… | grep -c "/Contents/PlugIns/"` prints more than `0`.

**Repository and git:**
- Never push or touch `main`. Run one `git` command per shell call. Commit with `git commit -F <file outside the worktree>`, with the harness's attribution lines.
- The repository is public: nothing personal in tracked files or messages. Run `git grep -n <your login name>` (typed literally) before each commit → nothing.
- Do not edit specs, other plans, `docs/adr/*`, or the existing files in `widget/CoreTests/Fixtures/`.

**Coding guidelines (every task):**
1. Think first.
2. Simplicity.
3. Surgical changes.
4. Every task ends in a verifiable check.
5. Comments only for what the code cannot show.

**Schema rules (ADR-0015, from PR 0).** Every new persisted field is optional or defaulted and decodes with `decodeIfPresent`. Readers ignore unknown keys. A writer that rebuilds a file starts from the previous value. Data-format fixtures are read-compatibility goldens; a writer test may change only for a recorded decision, and says so.

**Swift and build:**
- `KsefCore` imports only `Foundation`, `Security`, `CryptoKit`, `CommonCrypto`.
- Regenerate after adding files or editing `widget/project.yml`: `xcodegen generate --spec widget/project.yml --project widget`.
- `CORE_TESTS`, `WIDGET_TESTS`, `APP_TESTS`, `E2E_BUILD` and `GREEN` are as in the PR 0 plan. The render variables are `TEST_RUNNER_WIDGET_RENDER_DIR` (widget, menu) and `TEST_RUNNER_SETTINGS_RENDER_DIR` (app).
- **Counts at the start** (after PR 0, per its plan): `KsefCoreTests` 281, `KsefWidgetTests` 46, `KsefAppTests` 7, `KsefE2ETests` 4. If they differ, start from the actual numbers and apply this plan's deltas.

**Clocks and certificates:**
- The frozen fixture certificates expire 2026-12-26T18:29:26Z. Never check them against the wall clock, and never check expiry inside `Certificate.init` or `loadCredentials`.
- `TestCredentials` certificates are made at real time; every expiry test sets its clock relative to the parsed `notAfter`.

**Copy.** Polish, exactly as pinned in spec 7.4 and 7.8–7.11 (repeated below where used); English for code and logs. Attacker-controlled text always goes through `displayText`, then `Text(verbatim:)` in SwiftUI or a plain `NSMenuItem.title` (never `attributedTitle`).

## Review Focus

1. **The installed widget and a snapshot from the new writer.** It decodes, and a snapshot from the installed writer still decodes in the new widget. Tests: Task 3 (`ContractTests`).
2. **A hostile seller** (bidi override, controls, Markdown, 300 characters) is safe in the snapshot, the widget row and the menu title, and the NIP stays visible beside it. Tests: Task 3 (`testDisplayTextRules`, `testWritesTheCredentialNoticeAndSellerNipLast`) and Task 7 (`testHostileSellerCannotReorderOrBreakTheTitle`).
3. **A reminder that was posted is never repeated across restarts; a failed one is retried.** Test: Task 2.
4. **A scheduled run after a rebuild** never touches the Keychain, so it never raises or waits on a prompt, and its failure is visible. Tests: Task 6 (`testUnattendedRunsNeverReadTheKeychain`). The real behaviour after an ad-hoc reinstall is an owner check.
5. **A run held for more than 15 minutes** shows in the menu and turns the icon to a warning, even with no event: the icon is re-checked on a timer. Tests: Task 5 (`testRunStuck`), Task 7 (wiring compiled).

---

## File structure

```
widget/
  project.yml                         # T3: KsefCore + Shared/DisplayText.swift; KsefCoreTests + Shared/Snapshot.swift;
                                      #     app compiles Shared; T9: app info.properties KSeFBuild
  App/Info.plist                      # T9 NEW (XcodeGen-generated, tracked)
  Shared/
    DisplayText.swift                 # T3 NEW
    Snapshot.swift                    # T3: sellerNip, credentialNotice
    Health.swift                      # T5 NEW
    WidgetModel.swift                 # T3: sanitised seller; T5: banner from Health
    MenuModel.swift                   # T7 NEW
  Core/
    Certificate.swift                 # T1: notAfter, fingerprint, derTime
    CredentialValidity.swift          # T2 NEW: model, copy, reminder
    AppPaths.swift                    # T2: credentialReminder
    WidgetSnapshot.swift              # T3: fields, displayText, 0700/0600
    Run.swift                         # T4: expired-credential reason, notice
    Shell.swift                       # T6 NEW: SettingsState, shouldFetch, menuStatus, PasswordCache, keychainReadError, versionLine
    Schedule.swift                    # T6: RunGate.startedAt
    (Secrets.swift unchanged)
    StatusLine.swift                  # T6: uses menuStatus
  App/
    AppModel.swift AppDelegate.swift StatusMenu.swift    # T6, T7
    SettingsView.swift SettingsWindow.swift              # T6 (auth outside gate), T8
  CoreTests/ CertificateTests, CredentialValidityTests (NEW), DisplayTextTests (NEW), ContractTests (NEW),
             WidgetSnapshotTests, RunTests, ShellTests (NEW), Support/TestCredentials.swift
  Tests/ HealthTests (NEW), MenuModelTests (NEW), WidgetModelTests, SnapshotTests, RenderTests, Fixtures
  AppTests/SettingsRenderTests.swift
scripts/build-app.sh install-app.zsh  # T9
.github/workflows/ci.yml              # T9
README.md AGENTS.md                   # T10
```

---

### Task 1: The certificate's expiry date and fingerprint

Spec 7.4. Size: small. Verified headlessly: fully.

**Files:** Modify `widget/Core/Certificate.swift`, `widget/CoreTests/Support/TestCredentials.swift`, `widget/CoreTests/CertificateTests.swift`.

**Interfaces:**
- Produces:
  ```swift
  struct Certificate { …; let notAfter: Date?; let fingerprint: String }   // fingerprint: SHA-256 of der, lowercase hex
  /// UTCTime (0x17, "YYMMDDHHMMSSZ", YY ≥ 50 → 19YY) or GeneralizedTime (0x18, "YYYYMMDDHHMMSSZ"); nil otherwise.
  func derTime(tag: UInt8, body: [UInt8]) -> Date?
  static func make(nip: String, keyType: KeyType, rsaBits: Int = 2048, days: Int = 30, in dir: URL) throws -> TestCredentialFiles
  ```

- [ ] **Step 1: Write the failing tests** (`CertificateTests`):
  1. `testNotAfterOfTheFrozenCertificates`: every `XadesVector` gives `notAfter == instant("2026-12-26T18:29:26Z")`.
  2. `testNotAfterInGeneralizedTime`:
     - **Setup.** A `days: 9000` EC certificate.
     - **Expected.** `notAfter` is not nil; `abs(notAfter − (Date() + 9000 days)) < 3600 s`; `KsefTime.iso(notAfter) >= "2050"`.
  3. `testDerTimeRules`:

     | Tag | Body | Expected |
     |---|---|---|
     | `0x17` | `261226182926Z` | 2026-12-26T18:29:26Z |
     | `0x17` | `491231235959Z` | 2049-12-31T23:59:59Z |
     | `0x17` | `500101000000Z` | 1950-01-01T00:00:00Z |
     | `0x18` | `20511231235959Z` | 2051-12-31T23:59:59Z |
     | `0x17` | `2612261829Z` | nil |
     | `0x17` | `261226182926` | nil |
     | `0x18` | `261226182926Z` | nil |
     | `0x04` | `261226182926Z` | nil |
     | `0x17` | `261332000000Z` | nil |

  4. `testFingerprintIsTheSha256OfTheDer`: for `xades-rsa`, `fingerprint == SHA256(der)` as lowercase hex, 64 characters.
- [ ] **Step 2: Implement.**
  - After the issuer, pop the validity field. With `try?` only, `notAfter = derTime` of its second child. No path throws, and no existing message changes.
  - `fingerprint` comes from `CryptoKit.SHA256`.
- [ ] **Step 3: Verify.** `XadesTests` untouched. `GREEN`; `KsefCoreTests` +4 (285).
- [ ] **Step 4: Commit** `feat(core): read the certificate's expiry date and fingerprint`.

---

### Task 2: Credential validity, copy and the reminder

Spec 6.3, 7.4. Size: medium. Verified headlessly: fully (the frozen certificate, fixed clocks, captured notifications).

**Files:** Create `widget/Core/CredentialValidity.swift`, `widget/CoreTests/CredentialValidityTests.swift`. Modify `widget/Core/AppPaths.swift` (`public let credentialReminder` = app folder + `credential-reminder.json`), `widget/CoreTests/SettingsTests.swift` (the `AppPaths` assertion).

**Interfaces:**
- Produces:
  ```swift
  public enum CredentialKind: Sendable { case certificate }   // a token mode (K6) would add a case
  public struct CredentialValidity: Equatable, Sendable {
      public let kind: CredentialKind; public let validUntil: Date; public let fingerprint: String
      public let daysLeft: Int    // Warsaw calendar days from today to the expiry date; 0 = today
      public let expired: Bool    // now >= validUntil
  }
  public enum CredentialTone: Sendable { case normal, warning, expired }
  public struct CredentialLine: Equatable, Sendable { public let text: String; public let tone: CredentialTone; public init(text:tone:) }
  func credentialValidity(certificate: Certificate, now: Date) -> CredentialValidity?   // nil without notAfter
  /// Reads the stored certificate without the key or its password; nil when missing or unreadable.
  public func credentialValidity(certificateURL: URL, now: Date) -> CredentialValidity?
  public func credentialMenuLine(_ v: CredentialValidity) -> String?          // nil when not expired and daysLeft > 30
  public func credentialSettingsLine(_ v: CredentialValidity) -> CredentialLine
  func credentialSnapshotNotice(_ v: CredentialValidity) -> String?           // nil when not expired and daysLeft > 30
  func expiredCredentialReason(_ validUntil: Date) -> String
  public func remindCredentialExpiry(
      certificateURL: URL, stateURL: URL, now: Date,
      notify: @Sendable (String, String) async throws -> Void, log: @Sendable (String) -> Void
  ) async
  ```

- [ ] **Step 1: Write the failing tests.**
  - **Setup.** The `xades-rsa` PEM is written to a temp `ksef-auth.crt`. `NA` = 2026-12-26T18:29:26Z, so `D` = `26.12.2026 19:29`. `TAIL` = `. Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach aplikacji.` `FP` = the fixture's fingerprint.
  1. `testDaysLeftCountsWarsawCalendarDays` (daysLeft, expired):

     | now | Result |
     |---|---|
     | 2026-11-25T22:59:59Z | (31, f) |
     | 2026-11-25T23:00:00Z | (30, f) |
     | 2026-11-26T10:00:00Z | (30, f) |
     | 2026-12-25T22:30:00Z | (1, f) |
     | 2026-12-25T23:30:00Z | (0, f) |
     | 2026-12-26T18:29:26Z | (0, t) |
     | 2026-12-27T12:00:00Z | (−1, t) |

  2. `testMenuLines`:

     | now | Line |
     |---|---|
     | 2026-11-25T10:00Z | nil |
     | 2026-11-26T10:00Z | `Certyfikat KSeF wygasa za 30 dni (26.12.2026 19:29)` |
     | 2026-12-24T10:00Z | `… za 2 dni (…)` |
     | 2026-12-25T10:00Z | `Certyfikat KSeF wygasa jutro (26.12.2026 19:29)` |
     | 2026-12-26T10:00Z | `Certyfikat KSeF wygasa dziś (26.12.2026 19:29)` |
     | 2026-12-26T19:00Z | `Certyfikat KSeF wygasł 26.12.2026 19:29` |

     Summer time: `validUntil` 2027-07-01T10:00Z at 2027-06-30T10:00Z → `Certyfikat KSeF wygasa jutro (01.07.2027 12:00)`.
  3. `testSettingsLines`:

     | Case | Line | Tone |
     |---|---|---|
     | 31 days | `Ważny do 26.12.2026 19:29` | `.normal` |
     | 30 days | `Ważny do 26.12.2026 19:29 — wygasa za 30 dni. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.` | `.warning` |
     | jutro / dziś | the same with `— wygasa jutro.` / `— wygasa dziś.` | `.warning` |
     | expired | `Wygasł 26.12.2026 19:29 — pobieranie nie działa. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.` | `.expired` |

  4. `testSnapshotNoticeAndExpiredReason`:
     - nil at 31 days;
     - `Certyfikat KSeF wygasa 26.12.2026 19:29 — wybierz nowy w Ustawieniach.` at 30 and at 0 days;
     - `Certyfikat KSeF wygasł 26.12.2026 19:29 — wybierz nowy w Ustawieniach.` when expired;
     - `expiredCredentialReason(NA) == "Certyfikat KSeF wygasł 26.12.2026 19:29. Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach."`
  5. `testReadsTheCertificateWithoutTheKey`: the file gives `validUntil == NA` and `fingerprint == FP`; a missing file and a file containing `x` give nil.
  6. `testRemindsOncePerThreshold`, at 11-26 → 11-26 again → 12-10 → 12-19 → 12-20 → 12-25 → 12-26T10 → 12-26T19:00Z. Expected counts: 1, 1, 1, 2, 2, 3, 3, 3.
     - Bodies: `"Certyfikat KSeF wygasa za 30 dni (26.12.2026 19:29)" + TAIL`, `"… za 7 dni …" + TAIL`, `"Certyfikat KSeF wygasa jutro (26.12.2026 19:29)" + TAIL`; title `KSeF: certyfikat wkrótce wygaśnie`.
     - After the first call, the state text is exactly `{"fingerprint":"<FP>","threshold":30}\n` with 0600.
     - The logs have `credential reminder sent threshold=30`, `=7` and `=1`, once each.
  7. `testAFirstLookAtFiveDaysSendsOneReminder`: 12-21 → 1 (threshold 7); 12-22 → 1; 12-25 → 2.
  8. `testAFailedNotificationIsRetriedAtTheNextRun`:
     - `notify` throws `KsefError("Powiadomienia są wyłączone")` → no state file, and the log `could not show the credential reminder: Powiadomienia są wyłączone`;
     - the next call succeeds → 1 notification, and the state is written.
  9. `testANewCertificateStartsOver`: state `{"fingerprint":"00","threshold":1}` → notified (30), and the state is rewritten.
  10. `testAnUnreadableStateCountsAsEmpty`: `garbage` → notified, and the pinned state text follows.
  11. `testNothingBeyondThirtyDaysOrWithoutACertificate`: 2026-11-25 → no notification and no state; with a missing certificate → no notification, no state and no log.
- [ ] **Step 2: Implement.**
  - `daysLeft` comes from a Warsaw Gregorian calendar, `startOfDay` to `startOfDay`.
  - `D` is built from `warsawDay` and `warsawTime`.
  - **Reminder:**
    1. Stop unless validity exists, is not expired and `daysLeft <= 30`.
    2. `due = [1, 7, 30].first { daysLeft <= $0 }!`.
    3. Lenient state read; stop when the fingerprint matches and `threshold <= due`.
    4. Post. A throw logs and stops.
    5. `writePrivately` the compact state. A throw logs `could not save the credential reminder: …`.
    6. Log the sent line.
- [ ] **Step 3: Verify.** `GREEN`; `KsefCoreTests` +11 (296).
- [ ] **Step 4: Commit** `feat(core): credential validity, copy and reminders`.

---

### Task 3: Display-safe text, snapshot fields and the contract cross-test

Spec 7.5–7.7, 5.5 (the golden). Size: medium. Verified headlessly: fully.

**Files:**
- Create: `widget/Shared/DisplayText.swift`, `widget/CoreTests/DisplayTextTests.swift`, `widget/CoreTests/ContractTests.swift`
- Modify: `widget/project.yml`, `widget/Core/WidgetSnapshot.swift`, `widget/Shared/Snapshot.swift`, `widget/Shared/WidgetModel.swift`, `widget/CoreTests/WidgetSnapshotTests.swift`, `widget/Tests/Fixtures.swift`, `widget/Tests/WidgetModelTests.swift`

**Interfaces:**
- Produces:
  ```swift
  // Shared/DisplayText.swift — imports Foundation only; compiled into KsefCore, the app, the extension, KsefWidgetTests, KsefAppTests
  /// Cc → space; U+061C, U+200E, U+200F, U+202A–U+202E, U+2066–U+2069 removed; trimmed; longer than `limit` Characters → limit−1 + "…".
  func displayText(_ raw: String, limit: Int) -> String
  struct WidgetInvoice { …; let sellerNip: String? }               // Core
  struct WidgetSnapshot { …; let credentialNotice: String? }       // Core, last field
  func buildSnapshot(…, yearSummary: YearSummaryLine? = nil, credentialNotice: String? = nil) -> WidgetSnapshot
  struct Snapshot.Invoice { …; var sellerNip: String? }            // Shared, var: decoded when present
  struct Snapshot { …; var credentialNotice: String? }
  ```
  - **JSON.** Invoice keys: `…, "seller", "sellerNip"?, "invoiceNumber", …`. `"credentialNotice"` comes after `"yearSummary"`. Both are omitted when nil.
  - **Seller.** `widgetInvoice` writes `seller: displayText(sellerLabel(…), limit: 200)` and `sellerNip: entry.sellerNip`.
  - **Permissions.** `writeSnapshot` creates the folder with 0700 and writes the file 0600 (`writePrivately`).

- [ ] **Step 1: Project.** In `widget/project.yml`:
  - `KsefCore` sources `[Core, Shared/DisplayText.swift]`;
  - `KsefCoreTests` gains `Shared/Snapshot.swift`;
  - `KsefWidget` (the app) sources `[App, Shared]`;
  - `KsefAppTests` gains `Shared` (replacing the single `Shared/KsefLink.swift`).

  The extension and `KsefWidgetTests` already compile all of `Shared`. Regenerate.
- [ ] **Step 2: Write the failing tests.**
  1. `DisplayTextTests.testDisplayTextRules`:
     - `"\u{202E}LTR\u{2066}x\u{2069}\nline2\t**b**"` with limit 100 → `"LTRx line2 **b**"`;
     - `"  a\u{0001}b  "` → `"a b"`;
     - a 300-character `"x"` string with limit 200 → 199 `"x"` + `"…"`;
     - `"Zażółć gęślą jaźń"` unchanged;
     - `"👨‍👩‍👧"` (ZWJ sequence) unchanged.
  2. `WidgetSnapshotTests.testWritesTheCredentialNoticeAndSellerNipLast`:
     - **Setup.** `buildSnapshot` with one invoice from the formats golden's index entry 3 (`Acme`) and `yearSummary (…43,60 PLN…, false)`. Notice: `Certyfikat KSeF wygasa 26.12.2026 19:29 — wybierz nowy w Ustawieniach.`
     - **Expected.** The invoice object contains `"seller": "Acme Sp. z o.o.",\n      "sellerNip": "<its NIP>",`, and the file ends with `"credentialNotice": "Certyfikat KSeF wygasa 26.12.2026 19:29 — wybierz nowy w Ustawieniach."\n}\n`.
  3. `WidgetSnapshotTests.testWritesTheTypeScriptBytes` (changed, by decision ADR-0017 under ADR-0015 rule 5):
     - The expected text is the frozen `snapshotJson`, with every invoice gaining its `sellerNip` line and the first seller replaced by `displayText(<golden seller>, limit: 200)`.
     - Add one comment line saying this.
     - The fixture file is not edited.
  4. `WidgetSnapshotTests.testTheSnapshotIsPrivate`: after `writeSnapshot` into `<temp>/new/widget.json`, the folder is `0o700` and the file `0o600`.
  5. `ContractTests` (`KsefCoreTests`, compiling `Shared/Snapshot.swift`):
     - `testTheWidgetDecodesWhatTheWriterWrites`: a real `writeSnapshot` output, with and without `yearSummary`, `credentialNotice` and `sellerNip`, decodes with `SnapshotFile.decode` to the same values;
     - `testTheWidgetStillDecodesTheFrozenSnapshot`: `formats.json` `snapshotJson` decodes.
  6. `WidgetModelTests.testRowsShowDisplaySafeSellers`: a snapshot from the installed writer whose seller holds `"\u{202E}Evil\n"` → `row.seller == "Evil"`.

  Run `CORE_TESTS` and `WIDGET_TESTS` → failures.
- [ ] **Step 3: Implement** as in Interfaces. `WidgetModel.row` applies `displayText(seller, limit: 200)`.
- [ ] **Step 4: Verify.** `GREEN`; `KsefCoreTests` +5 (301), `KsefWidgetTests` +1 (47).
- [ ] **Step 5: Commit** `feat: display-safe text in the snapshot; seller NIP and credential notice fields; snapshot contract cross-tested`.

---

### Task 4: The run names an expired credential and writes the notice

Spec 6.4, 7.4, 7.5. Size: small. Verified headlessly: fully.

**Files:** Modify `widget/Core/Run.swift`, `widget/CoreTests/RunTests.swift`.

- [ ] **Step 1: Write the failing tests.**
  - **Rig changes.** The `RunTests` rig gains `start: Date = START`. The helper `certificateNotAfter()` parses the rig's certificate. `NA` is that date.
  1. `testACredentialCloseToExpiryPutsTheNoticeInTheSnapshot`: `start: NA − 10 days` → status complete; the snapshot's `credentialNotice` equals `credentialSnapshotNotice(...)` and starts with `Certyfikat KSeF wygasa `; no notifications.
  2. `testAFreshCredentialWritesNoNotice`: the default rig → no `credentialNotice` key.
  3. `testALoginRejectedAfterExpiryNamesTheExpiredCertificate`: `start: NA + 1 h`, auth 460 (`Nieważny certyfikat.`) →
     - failed, `reason == expiredCredentialReason(NA)`;
     - one notification `("KSeF: błąd pobierania faktur", <reason>)`;
     - a log line starting `login failed with an expired certificate: Uwierzytelnienie w KSeF nieudane (kod 460`;
     - a notice starting `Certyfikat KSeF wygasł `.
  4. `testAnExpiredCertificateKsefStillAcceptsKeepsFetching`: `start: NA + 1 h`, `invoices: [1]` → complete, saved 1.
  5. `testADryRunNamesAnExpiredCertificate`: the 460 rig with `dryRun` → `connectionCheckResult(summary).text == "Błąd: " + expiredCredentialReason(NA)`.
- [ ] **Step 2: Implement.**
  - Wrap only `authenticate(...)`: on a throw, when `credentials.certificate.notAfter` is set and `now() >= notAfter`, log the pinned line and throw `KsefError(expiredCredentialReason(notAfter))`.
  - At the end, `credentialNotice: credentialValidity(certificateURL: options.certificateURL, now: finishedAt).flatMap(credentialSnapshotNotice)`.
- [ ] **Step 3: Verify.** All earlier `RunTests` unchanged. `GREEN`; `KsefCoreTests` +5 (306).
- [ ] **Step 4: Commit** `feat(core): name an expired certificate; credential notice in the snapshot`.

---

### Task 5: One health model; the widget banner renders it

Spec 7.8. Size: medium. Verified headlessly: model rules and PNG renders.

**Files:** Create `widget/Shared/Health.swift`, `widget/Tests/HealthTests.swift`. Modify `widget/Shared/WidgetModel.swift`, `widget/Tests/Fixtures.swift`, `widget/Tests/RenderTests.swift`.

**Interfaces:**
- Produces:
  ```swift
  enum HealthSeverity: Equatable { case error, warning }
  enum HealthKind: Int, Comparable { case unreadable, stale, runStuck, failed, credentialExpired, partial,
                                      credentialExpiring, notificationsOff, alertStyleNone, loginItem }
  struct HealthIssue: Equatable { let kind: HealthKind; let text: String; let severity: HealthSeverity }
  enum LoginItemFact: Equatable { case enabled, off, needsApproval }
  struct CredentialFact: Equatable { let menuLine: String; let expired: Bool }
  struct HealthFacts: Equatable {
      var runStartedAt: Date?; var notificationsAllowed: Bool?; var alertStyleNone: Bool
      var loginItem: LoginItemFact; var credential: CredentialFact?
  }
  /// facts == nil in the widget: credential state then comes from snapshot.credentialNotice.
  func health(_ snapshot: Result<Snapshot, SnapshotLoadError>, facts: HealthFacts?, now: Date) -> [HealthIssue]
  func iconWarns(_ issues: [HealthIssue]) -> Bool   // any .error
  ```
  `WidgetModel.make` takes its banner from `health(result, facts: nil, now:).first`, keeping today's `.missing` banner (not a health issue). Tone: `.error` → `.error`, `.warning` → `.warning`.

- [ ] **Step 1: Write the failing tests** (`HealthTests`; the texts are those of spec 7.8, repeated here):
  1. `testOrderAndTextsWithAllFacts`.
     - **Setup.** A stale, failed (`reason X`) snapshot with a `credentialNotice`. Facts: `runStartedAt` = now − 20 min, `notificationsAllowed` false, `alertStyleNone` true, `loginItem` `.off`, credential `("Certyfikat KSeF wygasa za 5 dni (…)", false)`.
     - **Expected kinds, in order:** stale, runStuck, failed, credentialExpiring, notificationsOff, alertStyleNone, loginItem.
     - **Expected texts:**
       - `Dane nieaktualne — ostatnia aktualizacja 26.11 14:00`;
       - `Pobieranie trwa od <HH:mm> — jeśli widać okno Pęku kluczy, potwierdź je.`;
       - `Błąd pobierania: X`;
       - the menu line;
       - `Powiadomienia są wyłączone — włącz je w Ustawieniach systemowych`;
       - `Powiadomienia KSeF nie pojawiają się na ekranie — w Ustawieniach systemowych › Powiadomienia › KSeF wybierz styl „Banery” lub „Alerty”.`;
       - `KSeF nie uruchomi się po zalogowaniu — włącz to w Ustawieniach…`.
  2. `testWidgetUsesTheSnapshotOnly`: with `facts: nil`, a complete fresh snapshot with a notice → `[credentialExpiring(notice text, .warning)]`; with `.partial` → partial first, then credential.
  3. `testRunStuck`: `runStartedAt` = now − 14 min → no issue; now − 16 min → runStuck, `.error`.
  4. `testLoginItemNeedsApproval`: → `Zatwierdź KSeF w Ustawieniach systemowych › Ogólne › Rzeczy otwierane podczas logowania.`, `.warning`.
  5. `testIconWarnsOnErrorsOnly`: only `.partial` + `alertStyleNone` → false; plus `notificationsOff` → true.
  6. `testCredentialExpiredIsAnError`: credential fact `expired: true` → kind `credentialExpired`, `.error`, ordered after failed.

  All existing `WidgetModelTests` must pass unchanged.

  **Renders** (new): `medium-credential`, `medium-credential-dark`, `medium-credential-summary` (one row), `large-credential-summary`.

  Run `WIDGET_TESTS` → compile failure.
- [ ] **Step 2: Implement** `Health.swift` and the `WidgetModel` banner switch.
- [ ] **Step 3: Verify and render.** `TEST_RUNNER_WIDGET_RENDER_DIR="$PWD/widget/build/renders"` + `WIDGET_TESTS` → succeeded, `KsefWidgetTests` +10 (57). Open the four new PNGs: the banner is complete, and the medium widget with banner and footer shows one row, unclipped. `GREEN`.
- [ ] **Step 4: Commit** `feat(shared): one health model; the widget banner renders it`. List the PNGs.

---

### Task 6: Shell decisions in Core; the gate and the Keychain (P7, P9)

Spec 7.9. Size: medium. Verified headlessly: fully in Core, with a counting read closure. The real behaviour after an ad-hoc reinstall is an owner check.

**Files:** Create `widget/Core/Shell.swift`, `widget/CoreTests/ShellTests.swift`. Modify `widget/Core/Schedule.swift`, `widget/Core/StatusLine.swift`, `widget/App/AppModel.swift`, `widget/App/AppDelegate.swift`, `widget/App/SettingsWindow.swift`.

**Interfaces:**
- Produces:
  ```swift
  public enum SettingsState: Equatable, Sendable { case missing, broken, ready(Settings)
      public var settings: Settings? { get }; public var isConfigured: Bool { get } }
  public func loadSettingsState(_ url: URL) -> SettingsState
  public func shouldFetch(state: SettingsState, lastRunAt: Date?, now: Date) -> Bool   // ready, verified, RunSchedule.isDue
  public struct MenuStatus: Equatable { public let line: String; public let canFetch: Bool; public let configured: Bool; public let showsOutcome: Bool }
  public func menuStatus(state: SettingsState, gateRunning: Bool, snapshot: SnapshotStatus?) -> MenuStatus
  // RunGate gains `public private(set) var startedAt: Date?` (set with isRunning, cleared after)
  // SecretStore and KeychainSecretStore are unchanged: no non-interactive flag (spec 7.9 says why).
  public let keychainNeedsConfirmation = "Pęk kluczy wymaga potwierdzenia — wybierz „Pobierz teraz” w menu KSeF."
  /// Attended triggers return the cached password or read the store (which may prompt); unattended ones never read:
  /// they return the cached password or throw KsefError(keychainNeedsConfirmation).
  @MainActor public func keyPasswordForRun(trigger: String, cache: PasswordCache, read: () throws -> String) throws -> String
  @MainActor public final class PasswordCache {
      public init(); public private(set) var generation: Int
      public func value() -> String?
      public func store(_ password: String, readAt generation: Int)   // ignored when generation changed since
      public func forget()                                             // generation += 1, value = nil
  }
  public func isAttended(trigger: String) -> Bool   // "manual", "verified", "launch" → true; "schedule", "wake" → false
  ```
  `SettingsState` moves from `AppModel.swift` to Core.

- [ ] **Step 1: Write the failing tests** (`ShellTests`):
  1. `testLoadSettingsState`: a missing file → `.missing`; garbage → `.broken`; a valid file → `.ready`.
  2. `testShouldFetch`: `.missing` → false; ready but not verified → false; verified with `lastRunAt` 59 min ago → false, 60 min ago → true, nil → true.
  3. `testMenuStatus`:

     | Input | line | canFetch | showsOutcome |
     |---|---|---|---|
     | `.missing` | `Nie skonfigurowano — otwórz Ustawienia…` | false | false |
     | ready, not verified | `Sprawdź połączenie w Ustawieniach, aby zacząć pobieranie` | false | false |
     | ready, verified, gate running | `Pobieranie w toku…` | false | false |
     | ready, verified, snapshot complete at 2026-11-26T13:00:41Z | `Ostatnio 26.11 14:00 — zakończone` | true | true |
     | `.broken` with no snapshot | `Jeszcze nie pobierano` | — | false |

  4. `testTheGateRecordsItsStart`: inside `runIfIdle`, `startedAt` is set; after it, nil.
  5. `testPasswordCacheIgnoresAReadStartedBeforeAForget`: read generation 0 → `forget()` → `store("old", readAt: 0)` → `value() == nil`; `store("new", readAt: 1)` → `"new"`.
  6. `testUnattendedRunsNeverReadTheKeychain`: `isAttended` gives `schedule` false, `wake` false, `manual` true, `verified` true, `launch` true. With an empty cache, `keyPasswordForRun(trigger: "schedule", …)` and `"wake"` throw `keychainNeedsConfirmation`, and the `read` closure (a counter) is called **0** times. With a cached password, they return it without reading. `"manual"` with an empty cache reads once and caches.
  7. `testAReadStartedBeforeAForgetIsNotCached`: an attended read whose generation was taken before a `forget()` returns its value but leaves the cache empty.
  8. `testAppPathsAndStatusLineUnchanged`: every existing `StatusLineTests` passes, with `menuStatusLine` now built from `menuStatus`.
  9. `testVersionLine`: `["CFBundleShortVersionString": "1.0", "KSeFBuild": "a1b2c3d-dirty"]` → `Wersja 1.0 (a1b2c3d-dirty)`; nil → `Wersja 1.0 (dev)`. `public func versionLine(_ info: [String: Any]?) -> String` lives in `Shell.swift`.
- [ ] **Step 2: Implement** Core as in Interfaces. `Secrets.swift` is not changed.
- [ ] **Step 3: Wire the shell.**
  - `AppModel` uses `PasswordCache`. `fetch(trigger:)` gets its password through `keyPasswordForRun(trigger:cache:read:)`; the read is the existing detached Keychain read, with the generation taken before it. The thrown message goes through `reportSetupFailure`.
  - `prepareConfiguredLaunch` stores its read with the generation taken before it.
  - `AppDelegate.tick` uses `shouldFetch`; `menuContent` uses `menuStatus`.
  - `SettingsWindow.performSave` calls `Notifier.requestAuthorizationIfNeeded()` after `gate.runIfIdle` has returned.
- [ ] **Step 4: Verify.** `GREEN`; `KsefCoreTests` +9 (315). `APP_TESTS` compiles the shell.
- [ ] **Step 5: Commit** `refactor: shell decisions in Core; gate start time; no Keychain prompt in unattended runs`.

---

### Task 7: The menu renders the snapshot and the health issues

Spec 7.8, 7.11. Size: medium. Verified headlessly: the menu model in `KsefWidgetTests` (hostile fixtures); the shell compiles. Left for the owner: the real menu.

**Files:** Create `widget/Shared/MenuModel.swift`, `widget/Tests/MenuModelTests.swift`. Modify `widget/App/StatusMenu.swift`, `widget/App/AppDelegate.swift`, `widget/App/AppModel.swift`.

**Interfaces:**
- Produces:
  ```swift
  struct MenuModel: Equatable {
      struct Line: Equatable { let text: String; let warning: Bool }
      struct Row: Equatable { let title: String; let url: URL? }
      let issues: [Line]          // health issues minus failed/partial when showsOutcome
      let summary: Line?
      let rows: [Row]
      let emptyText: String?
      static func make(_ result: Result<Snapshot, SnapshotLoadError>, facts: HealthFacts, now: Date, showsOutcome: Bool) -> MenuModel
  }
  func menuInvoiceTitle(seller: String, sellerNip: String?, amount: String, date: String) -> String
  // "\u{2068}" + displayText(seller, limit: 40) + "\u{2069}" + (nip and seller != "NIP <nip>" ? " · NIP <nip>" : "") + " — <amount> — <DD.MM>"
  ```

- [ ] **Step 1: Write the failing tests** (`MenuModelTests`, using `Fixtures.snapshot`):
  1. `testRowTitles`: `Acme Sp. z o.o.`, NIP `1111111111`, `1230,00 PLN`, 2026-11-26 → `"\u{2068}Acme Sp. z o.o.\u{2069} · NIP 1111111111 — 1230,00 PLN — 26.11"`; with the URL. The seller `NIP 1111111111` → no repeated NIP part. A nil `sellerNip` (an old snapshot) → no NIP part.
  2. `testLongSellerIsCutAtFortyCharacters`.
  3. `testHostileSellerCannotReorderOrBreakTheTitle`: the seller `"\u{202E}LTR\u{2066}x\u{2069}\nline2\t**b** [y](https://e.example)"` → the title starts with `"\u{2068}LTRx line2 **b** [y](https://e.example)\u{2069} · NIP"`, with no `\n` or `\t`, and exactly one U+2068 and one U+2069.
  4. `testDisallowedLinkHasNoUrl`.
  5. `testIssuesFollowTheHealthModel`: a failed fresh snapshot → `showsOutcome: true` gives no `Błąd pobierania` line; `false` gives it. Stale shows with either.
  6. `testMissingSnapshotShowsNoRowsAndNoIssueForIt`.
  7. `testUnreadableSnapshotIsAnIssue`: `Nie można odczytać danych widżetu: bad`.
  8. `testSummaryAndEmptyText`: the summary is copied with its warning; `Brak zapisanych faktur.` for an empty, not-failed snapshot.
  9. `testCredentialLineComesFromFactsNotTheSnapshot`: a snapshot notice X plus a facts credential Y → exactly one credential line, Y.
  10. `testAllEightRows`: 8 invoices → 8 rows.

  Run `WIDGET_TESTS` → compile failure.
- [ ] **Step 2: Implement `MenuModel.swift`.**
- [ ] **Step 3: Wire the shell.**
  - **`AppModel`** builds `HealthFacts`:
    - `runStartedAt` = `gate.startedAt`;
    - `notificationsAllowed` and `alertStyleNone` from `UNNotificationSettings`, refreshed on each menu open and timer tick (async; the last known value is used);
    - `loginItem` from `LoginItem.status`;
    - `credential` from `credentialValidity(certificateURL:now:).flatMap(credentialMenuLine)`.
  - **`StatusMenu.menuNeedsUpdate`** builds the items in the order of spec 7.11:
    - status line;
    - issue lines: disabled, with the ⚠ image; the credential line is enabled and opens **Ustawienia…**;
    - summary;
    - separator, rows (`representedObject` = URL, enabled only with a URL, opening through `AppDelegate.openLink`), empty text;
    - the actions;
    - separator, `versionLine(Bundle.main.infoDictionary)` (disabled), **Zakończ**.
  - **Icon.** `refreshIcon` uses `iconWarns(health(...))`. `AppDelegate` starts a 60-second repeating `Timer` that calls `refreshIcon`.
  - **Reminder.** `AppModel.fetch` calls `remindCredentialExpiry(certificateURL: paths.certificate, stateURL: paths.credentialReminder, now: Date(), notify: Notifier.post, log:)` after the widget reload.
  - Remove the old notification-warning line: the health model covers it.
- [ ] **Step 4: Verify.** `GREEN`; `KsefWidgetTests` +10 (67). `grep -rn "attributedTitle" widget/App widget/Shared` → nothing.
- [ ] **Step 5: Commit** `feat: the menu shows the widget's invoices, summary and health issues; credential reminders`.

---

### Task 8: The credential line in the settings window

Spec 7.4. Size: small. Verified headlessly: renders.

**Files:** Modify `widget/App/SettingsView.swift`, `widget/App/SettingsWindow.swift`, `widget/AppTests/SettingsRenderTests.swift`.

- [ ] **Step 1: Failing renders.** `SettingsForm` gains `var credentialLine: CredentialLine?`, and the helper gains the parameter. New renders:
  - `settings-credential-warning` (`Ważny do 26.12.2026 19:29 — wygasa za 12 dni. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.`, `.warning`);
  - `-warning-dark`;
  - `settings-credential-expired` (`Wygasł 26.12.2026 19:29 — pobieranie nie działa. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.`, `.expired`).
- [ ] **Step 2: Implement.**
  - The certificate row becomes a `VStack` of `fileRow` and `Text(verbatim:)` (`.caption`, `.secondary`/`.orange`/`.red`).
  - `makeForm` reads the stored certificate; `chooseFile` reads the chosen one; a successful credential save recomputes it.
  - The window footer shows `Wersja …` (as in the menu) in `.caption .secondary`.
- [ ] **Step 3: Verify and render.** `TEST_RUNNER_SETTINGS_RENDER_DIR=…` + `APP_TESTS` → `KsefAppTests` +3 (10). Open the PNGs. `GREEN`.
- [ ] **Step 4: Commit** `feat(app): credential validity and version in the settings window`.

---

### Task 9: Build identity, exact entitlements, safer install, CI renders (P15, P7)

Spec 7.10. Size: medium. Verified headlessly:
- the scripts by stand-in runs;
- the CI file by YAML lint and a local run of its skip check on a saved test log.

CI itself runs when the orchestrator opens the PR.

**Files:**
- Modify: `widget/project.yml`, `scripts/build-app.sh`, `scripts/install-app.zsh`, `.github/workflows/ci.yml`, `widget/CoreTests/ShellTests.swift`
- Create: `widget/App/Info.plist` (generated by XcodeGen from `info:`, tracked)

**Interfaces:**
- Consumes: `versionLine` (Task 6).

- [ ] **Step 1: (none: `versionLine` and its test are in Task 6.)**
- [ ] **Step 2: Build stamp.**
  - In `project.yml`, the app target gets `info: {path: App/Info.plist, properties: {KSeFBuild: "$(KSEF_BUILD)"}}`, and the base settings get `KSEF_BUILD: dev`.
  - `CFBundleVersion` must stay numeric (one to three integers), which is why `git describe` goes into its own key (spec 5.5).
  - `build-app.sh` passes `KSEF_BUILD="$(git -C $REPO describe --always --dirty)"` and `CURRENT_PROJECT_VERSION="$(git -C $REPO rev-list --count HEAD)"` to `xcodebuild`.
  - The menu and the settings footer already call `versionLine`; they now show the stamped build.
- [ ] **Step 3: Exact entitlements.** In `build-app.sh`, add `check_entitlements <bundle> [<expected .entitlements>]`:
  - normalise both sides with `plutil -convert xml1 -o - -`;
  - an empty `codesign -d --entitlements - --xml` output means "none";
  - fail with `error: <bundle> entitlements differ from <expected or none>`.

  Call it for the app (none) and the extension (`widget/Extension/Extension.entitlements`), after `check_hardened`. It must hold for any signature: it compares entitlements, not identities.
  - **Negative stand-in check** (no app build): run the function against `/System/Applications/Calculator.app` with the expected file `widget/Extension/Extension.entitlements` → it must print the error and return 1. Do not run Calculator.
- [ ] **Step 4: Keep the previous bundle.** In `install-app.zsh`, add `keep_previous <installed>`: when `$installed` exists, `ditto -c -k --keepParent "$installed" "${installed:h}/${installed:t:r}-previous.zip"`. `install_app` calls it right before `rm -rf`.
  - **Stand-in:** in a scratch folder, create `Foo.app/Contents/x`, `source scripts/install-app.zsh`, run `keep_previous <scratch>/Foo.app` → `Foo-previous.zip` exists, and `ditto -x -k` into another folder gives an identical tree (`diff -r`). Nothing is opened.
- [ ] **Step 5: CI** (`.github/workflows/ci.yml`):
  - **Xcode.** The "Select Xcode" step becomes:
    ```yaml
    XCODE=$(ls -d /Applications/Xcode_27*.app | grep -viE 'beta|release_candidate|_rc' | sort -V | tail -1)
    sudo xcode-select -s "$XCODE"
    ```
    plus the two version prints.
  - **Render folders.** A step `mkdir -p "$RUNNER_TEMP/renders"`, then append `TEST_RUNNER_WIDGET_RENDER_DIR=$RUNNER_TEMP/renders` and `TEST_RUNNER_SETTINGS_RENDER_DIR=$RUNNER_TEMP/renders` to `"$GITHUB_ENV"`.
  - **Test steps.** Each starts with `set -o pipefail` and pipes `xcodebuild … test 2>&1 | tee "$RUNNER_TEMP/<name>.log"`.
  - **Skip check.** A step "No skipped tests except the opt-in Keychain test":
    ```bash
    if grep -hE "Test Case .* skipped" "$RUNNER_TEMP"/*.log | grep -v KeychainAdapterTests; then echo "error: skipped tests" >&2; exit 1; fi
    ```
  - **Upload.** `- uses: actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9  # v7.0.2`, with `if: always()` and `name: renders`, `path: ${{ runner.temp }}/renders/*.png`, `if-no-files-found: error`. Re-check the SHA first: `gh api repos/actions/upload-artifact/git/ref/tags/v7.0.2 --jq .object.sha` must print it.
  - **Local check.** Run the skip check on a saved `CORE_TESTS` log: it prints nothing besides the Keychain test. Then run it on a log where a render test was skipped (run `WIDGET_TESTS` without the render variable): it must fail.
- [ ] **Step 6: Verify.** `GREEN`; `KsefCoreTests` unchanged (315). `zsh -n scripts/build-app.sh` and `zsh -n scripts/install-app.zsh` → no output.
- [ ] **Step 7: Commit** `build: version stamp, exact entitlements, previous bundle kept, CI renders and skip check`.

---

### Task 10: Docs, one TEST login, the single app build

Spec 10 (items 4–8). Size: small.

**Files:** Modify `README.md`, `AGENTS.md`.

- [ ] **Step 1: README.**
  - **"Running":** the menu contents (spec 7.11) and the health lines (spec 7.8 table); the icon rule and the 60-second re-check.
  - **"Desktop widget":** the banner now comes from the same health list.
  - **New section "Credential expiry":** the thresholds, the copy, the reminder file, the failure after expiry, and renewal (Aplikacja Podatnika KSeF → **Ustawienia…** → **Zapisz** → **Sprawdź połączenie**).
  - **"Build and install":** the version line, `KSeF-previous.zip` and how to restore it (`ditto -x -k ~/Applications/KSeF-previous.zip ~/Applications`, then open), and the entitlements check.
  - **"Troubleshooting":**
    - `Pęk kluczy wymaga potwierdzenia…` → choose **Pobierz teraz** and allow access;
    - `Certyfikat KSeF wygasł …` → renew.
  - **New section "After updating to the menu and credential reminder":** spec 10, items 4–8.
  - Every behaviour statement cites its Core or Shared function and test.
- [ ] **Step 2: AGENTS.md.**
  - The logic rule becomes spec 7.7's wording (Shared for what the widget or menu renders; Core for the rest).
  - "State": `credential-reminder.json` in the app folder; the snapshot folder is 0700.
  - "Known follow-ups": P11 (dead-man notification, pending the owner's 2-minute delivery check); applying `displayText` to notifications and the report (their formats are byte-pinned display goldens).
- [ ] **Step 3: Pre-build checks.**
  - `git status --short` → only the two docs.
  - `git grep -n <your login name>` → nothing.
  - The import check prints the four modules.
  - `GREEN`: `KsefCoreTests` 315, `KsefWidgetTests` 67, `KsefAppTests` 10.
- [ ] **Step 4: One TEST login.** Check the time. Then `xcodebuild … -scheme KsefE2ETests test -only-testing:KsefE2ETests/AuthE2ETests` → succeeded.
- [ ] **Step 5: Build the app, once.** Run `scripts/build-app.sh` and read the whole output. Expect:
  - no warnings in `widget/`;
  - the hardened-runtime line;
  - the new entitlements checks passing;
  - `cdhash`;
  - `built … (not installed)`.

  Then: `/usr/libexec/PlistBuddy -c "Print :KSeFBuild" widget/build/Build/Products/Release/KSeF.app/Contents/Info.plist` prints the `git describe` of `HEAD`, and `… "Print :CFBundleVersion"` prints an integer. Then run both `pluginkit` checks. Do not open the app.
- [ ] **Step 6: Commit** `docs: menu, health, credential expiry, build identity and owner checks`.

---

## Done when

- `KsefCoreTests` 315, `KsefWidgetTests` 67 and `KsefAppTests` 10 pass offline. `KsefE2ETests` compiles, and `AuthE2ETests` passed once on TEST.
- The 4 widget and 3 settings PNGs were looked at, with paths reported.
- The scripts' stand-in checks passed.
- The app was built once, not installed or launched. The `pluginkit` check prints `0`. `git status` is clean.

## Verifiable headlessly vs left for the owner

| Task | Implementer verifies | Owner verifies after installing (spec 10) |
|---|---|---|
| 1–4 | parsing, copy, reminder memory, sanitised snapshot, contract, run wording | the real certificate's date; the 30-day notification when due (item 5) |
| 5 | health ordering, widget renders | the widget banner and the 0600 snapshot read (item 6) |
| 6 | shell decisions, password cache, no Keychain read in unattended runs | no Keychain prompt in a scheduled run after a rebuild (item 7) |
| 7–8 | menu model with hostile data, settings renders | the real menu and clicks (item 4) |
| 9 | version line, entitlements check (both ways), zip stand-in, CI skip check locally | `Wersja …` matches the installed commit; `KSeF-previous.zip` (item 8); after the rebuild, a scheduled run raises no Keychain prompt (item 7) |
| 10 | one ad-hoc build, one TEST login | — |
