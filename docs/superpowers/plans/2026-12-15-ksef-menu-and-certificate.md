# KSeF Menu Parity and Certificate Expiry Implementation Plan (PR A)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The menu-bar menu shows what the widget shows: the year summary line and the latest invoices with their KSeF links. The owner is warned before their KSeF certificate expires: notifications at 30, 7 and 1 days left, a visible state in the menu, the settings window and the widget, and a failure that names the expired certificate.

**Architecture:**
- In `KsefCore` (test-first):
  - the certificate's `notAfter` is parsed leniently;
  - a pure expiry model holds the pinned Polish copy;
  - a reminder step keeps its memory in the app folder;
  - `run()` names an expired certificate after a failed login and writes an optional `certificateNotice` into the snapshot.
- The widget shows that notice as its lowest-priority banner.
- The app compiles the widget's `Snapshot` and `WidgetModel` so the menu reuses their rules through a small pure `InvoiceMenu`. The shell calls the reminder after each run.
- Docs and a single app build close the change.

**Tech Stack:** Swift 6 (language mode 6.0), Xcode `xcodebuild`, XcodeGen (`/opt/homebrew/bin/xcodegen`), XCTest, Foundation, Security, AppKit, SwiftUI, WidgetKit; macOS 14.0 deployment target on Apple Silicon.

**Spec:** `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md`. Read sections 1–7.5 and 8–10 first; section numbers below refer to it. ADRs: ADR-0014 (this PR), ADR-0006 (snapshot), ADR-0011 (app folder), in `ADR.md`.

## Global Constraints

**Safety — the owner's app is installed, configured and running with real credentials and real invoice data (orchestrator's hard rules, also in `AGENTS.md`):**
- **Never read, list or touch:**
  - `~/Applications/KSeF.app`;
  - `~/Library/Application Support/local.ksef-daily-fetch.KsefWidget/`;
  - `~/Library/Application Support/ksef-daily-fetch/`;
  - the owner's invoice folder (default `~/Documents/KSeF`);
  - `~/.config/ksef-daily-fetch/`;
  - the Keychain: never run `security`, never instantiate `KeychainSecretStore`, never set `KSEF_KEYCHAIN_TEST`;
  - `config.json` in the main checkout.

  Never run anything from the main checkout; work only in the worktree and on the branch the orchestrator gives you for PR A.
- **Never launch, quit, kill or signal the app.** No unconfigured smoke launch either: the owner's app folder exists. Never run `open`, `pkill`, `killall`, `osascript`, `launchctl`, or `scripts/build-app.sh --install`. Never pass a signing identity or `DEVELOPMENT_TEAM`. Never show a real notification.
- **Building.** The test bundles (`KsefCoreTests`, `KsefWidgetTests`, `KsefAppTests`, `KsefE2ETests`) may be built and run freely; none of them builds the app. **Build the app exactly once**, in Task 7 Step 5, with `scripts/build-app.sh` and no arguments. Never run `-scheme KsefWidget` or `-scheme SnapshotProbe` builds anywhere else.
- **Network.** Only to `https://api-test.ksef.mf.gov.pl/v2`, and only from `KsefE2ETests`, with self-signed certificates and random NIPs.
  - Never between 16:00 and 18:00 Europe/Warsaw: check `TZ=Europe/Warsaw date` first.
  - Never DEMO or PROD.
  - This plan runs only `AuthE2ETests`, once (Task 7). That is two logins and no metadata query.
- **After Task 7's build**, run `pluginkit -m -v -p com.apple.widgetkit-extension | grep -c "/widget/build/"`. It must print `0`. The filter leaves out the owner's installed copy; never print the unfiltered list.
  - Run `… | grep -c "/Contents/PlugIns/"` first. If that prints `0`, the output has no paths and the check proves nothing; say so in your report instead of claiming it passed.

**Repository and git:**
- Never push, never touch `main`. Run one `git` command per shell call, from the worktree directory: no heredocs, no `&&` chains with git.
- Commit with `git commit -F <message file>`, the file outside the worktree (e.g. `$TMPDIR`). Every commit message ends with the attribution lines your harness provides.
- The repository is **public**. Tracked files and commit messages carry no real name, e-mail, owner NIP, Team ID, signing identity, home-directory path, or names of other apps or projects; write home paths as `~/…`. Before each commit, run `git grep -n <your login name>` (type the name literally) → no output.
- Do not edit `docs/superpowers/specs/*` or `docs/superpowers/plans/*` other than this plan's checkboxes, nor `docs/adr/*`.

**Coding guidelines (follow them in every task):**
1. Think first — state assumptions; push back if something simpler exists.
2. Simplicity — minimum code; no unrequested features, single-use abstractions, speculative flexibility, or handling for impossible cases.
3. Surgical changes — every changed line traces to the request; match existing style; don't touch adjacent code; remove what your change orphaned.
4. Goal-driven — every task ends in a verifiable check.
5. Comments — write code that needs none. A comment is either a directive a tool reads, or one or two lines saying what the code cannot show: why this and not the obvious alternative, a constraint, a unit, a gotcha.

**Swift and build:**
- No third-party packages, no Swift Package Manager. `KsefCore` imports only `Foundation`, `Security`, `CryptoKit`, `CommonCrypto`: `grep -rhoE "^import [A-Za-z0-9]+" widget/Core | sort -u` prints only those four.
- Regenerate the project after adding or removing a file or editing `widget/project.yml`: `xcodegen generate --spec widget/project.yml --project widget`.
- Commands (all with `-project widget/KsefWidget.xcodeproj -destination 'platform=macOS,arch=arm64' -derivedDataPath widget/build`):

  | Name | Command | Notes |
  |---|---|---|
  | `CORE_TESTS` | `xcodebuild … -scheme KsefCoreTests test` | |
  | `WIDGET_TESTS` | `xcodebuild … -scheme KsefWidgetTests test` | prefix `TEST_RUNNER_WIDGET_RENDER_DIR=<dir>` for PNGs |
  | `APP_TESTS` | `xcodebuild … -scheme KsefAppTests test` | prefix `TEST_RUNNER_SETTINGS_RENDER_DIR=<dir>` for PNGs |
  | `E2E_BUILD` | `xcodebuild … -scheme KsefE2ETests build-for-testing` | compiles, no network |

  `GREEN` means `CORE_TESTS`, `WIDGET_TESTS` and `APP_TESTS` each print `** TEST SUCCEEDED **` and `E2E_BUILD` prints `** TEST BUILD SUCCEEDED **`. Every commit is preceded by `GREEN`.
- Test counts today (`grep -c "func test"` summed per folder): `KsefCoreTests` 260, `KsefWidgetTests` 46, `KsefAppTests` 7, `KsefE2ETests` 4. Each task states the counts after it. Report the counts `xcodebuild` prints.

**Clocks and certificates (spec 5.2, 5.3):**
- The frozen fixture certificates (`XadesVector`) expire **2026-12-26T18:29:26Z**. No code and no test may compare them with the wall clock, and nothing may check expiry inside `Certificate.init` or `loadCredentials`.
- `TestCredentials` certificates are made at real time with 30 days of validity, while `RunTests` runs on a fake clock at 2026-11-26. Every expiry test sets its clock **relative to the parsed `notAfter`**.

**Copy:**
- Polish for every user-facing string, exactly as pinned below; English for code, comments, docs and log lines.
- Seller names are attacker-controlled. In SwiftUI always use `Text(verbatim:)`; in the menu only plain `NSMenuItem.title`, never `attributedTitle`.
- Log lines never carry tokens, passwords, key material or full URLs.

**Pinned values (spec 7.1–7.5).** `D` is `DD.MM.YYYY HH:mm` in Europe/Warsaw; `N` is `daysLeft`.
- Menu line:
  - `Certyfikat KSeF wygasa za N dni (D)` (2 ≤ N ≤ 30);
  - `Certyfikat KSeF wygasa jutro (D)` (N = 1);
  - `Certyfikat KSeF wygasa dziś (D)` (N = 0, not expired);
  - `Certyfikat KSeF wygasł D` (expired);
  - nothing otherwise.
- Settings line:
  - `Ważny do D` (normal);
  - `Ważny do D — wygasa za N dni. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.`, or with `— wygasa jutro.` / `— wygasa dziś.` (warning);
  - `Wygasł D — pobieranie nie działa. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.` (expired).
- Snapshot notice: `Certyfikat KSeF wygasa D — wybierz nowy w Ustawieniach.` / `Certyfikat KSeF wygasł D — wybierz nowy w Ustawieniach.`
- Notification: title `KSeF: certyfikat wkrótce wygaśnie`, body `<menu line>. Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach aplikacji.`
- Run failure: `Certyfikat KSeF wygasł D. Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach.`
- Reminder state `certificate-reminder.json` in the app folder: `{"notAfter":"<KsefTime.iso>","threshold":<1|7|30>}\n`, 0600.
- Log lines:
  - `certificate reminder sent threshold=<t>`;
  - `could not show the certificate reminder: <error>`;
  - `could not save the certificate reminder: <error>`;
  - `login failed with an expired certificate: <errorMessage>`.
- Menu row title: `\u{2068}<seller>\u{2069} — <amount> — <DD.MM>`. The seller is sanitised first: Cc → space; U+061C, U+200E, U+200F, U+202A–U+202E and U+2066–U+2069 removed; trimmed; cut to 40 `Character`s (39 + `…`).

## Review Focus

1. **The installed widget and a newer snapshot.** A snapshot without `certificateNotice` stays byte-identical, and the decoder ignores the field. Tests: Task 3 (`testWritesTheTypeScriptBytes` unchanged) and Task 4 (`testDecodesTheCertificateNotice`).
2. **Frozen fixture certificates after 26 December.** Nothing checks them against the clock. Tests: Task 1 (`testNotAfterOfTheFrozenCertificates`, no clock); `XadesTests` and `CertificateTests` unchanged otherwise.
3. **A hostile seller name in a menu title** (right-to-left override, newline, Markdown, isolates) cannot reorder the amount or break the line. Test: Task 5 (`testHostileSellerCannotReorderOrBreakTheTitle`).
4. **Reminders across restarts.** One that was posted is never repeated; one whose post failed is retried. Tests: Task 2 (`testRemindsOncePerThreshold`, `testAFailedNotificationIsRetriedAtTheNextRun`).
5. **A clock that says "expired" while KSeF still accepts the certificate** keeps fetching (no local stop). Test: Task 3 (`testAnExpiredCertificateKsefStillAcceptsKeepsFetching`).

---

## File structure

```
widget/
  project.yml                                    # T5: app + KsefAppTests compile Shared/Snapshot.swift, WidgetModel.swift
  Core/
    Certificate.swift                            # T1: notAfter, derTime
    CertificateExpiry.swift                      # T2 NEW: expiry model, copy, reminder
    AppPaths.swift                               # T2: certificateReminder
    Run.swift                                    # T3: expired-certificate reason, notice into the snapshot
    WidgetSnapshot.swift                         # T3: certificateNotice field
  Shared/Snapshot.swift WidgetModel.swift        # T4: certificateNotice, lowest banner
  App/
    InvoiceMenu.swift                            # T5 NEW: pure menu model
    StatusMenu.swift AppDelegate.swift AppModel.swift   # T5: menu contents, link opening, reminder call
    SettingsView.swift SettingsWindow.swift      # T6: certificate line
  CoreTests/
    CertificateTests.swift                       # T1
    Support/TestCredentials.swift                # T1: days parameter
    CertificateExpiryTests.swift                 # T2 NEW
    SettingsTests.swift                          # T2: AppPaths assertion
    RunTests.swift WidgetSnapshotTests.swift     # T3
  Tests/Fixtures.swift SnapshotTests.swift WidgetModelTests.swift RenderTests.swift   # T4
  AppTests/InvoiceMenuTests.swift                # T5 NEW
  AppTests/SettingsRenderTests.swift             # T6
README.md, AGENTS.md                             # T7
```

Unchanged: `widget/Extension/`, `widget/Probe/`, `widget/E2ETests/`, `scripts/`, `.github/`, `widget/CoreTests/Fixtures/`.

---

### Task 1: The certificate's expiry date

Spec 5.2, 7.2. Size: small. Verified headlessly: fully (offline tests).

**Files:**
- Modify: `widget/Core/Certificate.swift`, `widget/CoreTests/Support/TestCredentials.swift`, `widget/CoreTests/CertificateTests.swift`

**Interfaces:**
- Produces:
  ```swift
  struct Certificate { …; let notAfter: Date? }   // nil when the validity field cannot be read; never throws for it
  /// UTCTime (tag 0x17, "YYMMDDHHMMSSZ", YY ≥ 50 → 19YY) or GeneralizedTime (tag 0x18, "YYYYMMDDHHMMSSZ"); nil otherwise.
  func derTime(tag: UInt8, body: [UInt8]) -> Date?
  // TestCredentials
  static func make(nip: String, keyType: KeyType, rsaBits: Int = 2048, days: Int = 30, in dir: URL) throws -> TestCredentialFiles
  ```

- [ ] **Step 1: Write the failing tests** in `CertificateTests`:
  1. `testNotAfterOfTheFrozenCertificates`: for every `XadesVector.names`, `try Certificate(pem: vector.certificatePem).notAfter == instant("2026-12-26T18:29:26Z")`.
  2. `testNotAfterInGeneralizedTime`: `TestCredentials.make(nip: randomNip(), keyType: .ec, days: 9000, in: try temporaryDirectory())`, then `Certificate(pem: String(contentsOf: files.certificateURL, encoding: .utf8))`. Assert `notAfter` is not nil, `abs(notAfter.timeIntervalSince(Date().addingTimeInterval(9000 * 86_400))) < 3600`, and `KsefTime.iso(notAfter) >= "2050"`.
  3. `testDerTimeRules` (bytes are `Array("…".utf8)`):

     | Tag | Body | Expected |
     |---|---|---|
     | `0x17` | `261226182926Z` | `instant("2026-12-26T18:29:26Z")` |
     | `0x17` | `491231235959Z` | `instant("2049-12-31T23:59:59Z")` |
     | `0x17` | `500101000000Z` | `instant("1950-01-01T00:00:00Z")` |
     | `0x18` | `20511231235959Z` | `instant("2051-12-31T23:59:59Z")` |
     | `0x17` | `2612261829Z` | nil |
     | `0x17` | `261226182926` | nil |
     | `0x18` | `261226182926Z` | nil |
     | `0x04` | `261226182926Z` | nil |
     | `0x17` | `261332000000Z` | nil |

  Run `CORE_TESTS` → compile failure (no `notAfter`, no `derTime`, no `days:`).
- [ ] **Step 2: Implement.**
  - `TestCredentials` passes `days` to `-days`.
  - `derTime` builds `"YYYY-MM-DDTHH:MM:SSZ"` from ASCII digits and parses it with `KsefTime.millis`. Non-digits, a wrong length or a missing `Z` give nil.
  - In `Certificate.init`, after the issuer, pop the next field (the validity `SEQUENCE`). Take its second child with `try?` and set `notAfter = derTime(tag:body:)`. No path may throw or change the existing error messages.
- [ ] **Step 3: Verify.** `XadesTests.swift` untouched. `GREEN`; `KsefCoreTests` 263.
- [ ] **Step 4: Commit** `feat(core): read the certificate's expiry date`.

---

### Task 2: Expiry model, copy and the reminder

Spec 6.2, 7.2, 7.3. Size: medium. Verified headlessly: fully (offline tests with the frozen certificate and fixed clocks; notifications captured by a closure).

**Files:**
- Create: `widget/Core/CertificateExpiry.swift`, `widget/CoreTests/CertificateExpiryTests.swift`
- Modify: `widget/Core/AppPaths.swift` (`public let certificateReminder: URL` = app folder + `certificate-reminder.json`), `widget/CoreTests/SettingsTests.swift` (`testAppPathsLiveUnderTheGivenHome` asserts the new path)

**Interfaces:**
- Consumes: `Certificate.notAfter` (Task 1); `warsawDay`, `warsawTime`, `KsefTime`, `readIfExists`, `writePrivately`, `errorMessage`.
- Produces:
  ```swift
  public struct CertificateExpiry: Equatable, Sendable {
      public let notAfter: Date
      public let daysLeft: Int   // Warsaw calendar days from today's date to the expiry date; 0 = today, negative after
      public let expired: Bool   // now >= notAfter
  }
  public enum CertificateTone: Sendable { case normal, warning, expired }
  public struct CertificateLine: Equatable, Sendable {
      public let text: String
      public let tone: CertificateTone
      public init(text: String, tone: CertificateTone)   // explicit: KsefAppTests builds lines for renders
  }
  func certificateExpiry(notAfter: Date, now: Date) -> CertificateExpiry
  /// Nil for a missing or unreadable file, or a certificate without a readable notAfter.
  public func certificateExpiry(certificateURL: URL, now: Date) -> CertificateExpiry?
  public func certificateMenuLine(_ expiry: CertificateExpiry) -> String?        // nil when not expired and daysLeft > 30
  public func certificateSettingsLine(_ expiry: CertificateExpiry) -> CertificateLine
  func certificateSnapshotNotice(_ expiry: CertificateExpiry) -> String?         // nil when not expired and daysLeft > 30
  func expiredCertificateReason(_ notAfter: Date) -> String
  /// Never throws. Notifies at most once per call, and only for a threshold (30, 7, 1) not yet recorded for this notAfter.
  public func remindCertificateExpiry(
      certificateURL: URL, stateURL: URL, now: Date,
      notify: @Sendable (String, String) async throws -> Void, log: @Sendable (String) -> Void
  ) async
  ```

- [ ] **Step 1: Write the failing tests.**
  - **Setup.** Write `XadesVector.load("xades-rsa").certificatePem` to `<temp>/ksef-auth.crt`. Its `notAfter` is `NA = instant("2026-12-26T18:29:26Z")`, so `D` = `26.12.2026 19:29` and `TAIL = ". Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach aplikacji."`.
  - **Reminder helper.** It calls `remindCertificateExpiry(certificateURL:stateURL: <temp>/certificate-reminder.json, now:notify:log:)` and collects `(title, body)` and log lines in `Locked` arrays.
  1. `testDaysLeftCountsWarsawCalendarDays`: `certificateExpiry(notAfter: NA, now:)` gives (daysLeft, expired):

     | now | Result |
     |---|---|
     | `2026-11-25T22:59:59Z` | (31, false) |
     | `2026-11-25T23:00:00Z` | (30, false) |
     | `2026-11-26T10:00:00Z` | (30, false) |
     | `2026-12-25T22:30:00Z` | (1, false) |
     | `2026-12-25T23:30:00Z` | (0, false) |
     | `2026-12-26T18:29:26Z` | (0, true) |
     | `2026-12-27T12:00:00Z` | (-1, true) |

  2. `testMenuLines`: `certificateMenuLine` at:

     | now | Line |
     |---|---|
     | `2026-11-25T10:00:00Z` | nil |
     | `2026-11-26T10:00:00Z` | `Certyfikat KSeF wygasa za 30 dni (26.12.2026 19:29)` |
     | `2026-12-24T10:00:00Z` | `Certyfikat KSeF wygasa za 2 dni (26.12.2026 19:29)` |
     | `2026-12-25T10:00:00Z` | `Certyfikat KSeF wygasa jutro (26.12.2026 19:29)` |
     | `2026-12-26T10:00:00Z` | `Certyfikat KSeF wygasa dziś (26.12.2026 19:29)` |
     | `2026-12-26T19:00:00Z` | `Certyfikat KSeF wygasł 26.12.2026 19:29` |

     Summer time: `certificateMenuLine(certificateExpiry(notAfter: instant("2027-07-01T10:00:00Z"), now: instant("2027-06-30T10:00:00Z")))` == `Certyfikat KSeF wygasa jutro (01.07.2027 12:00)`.
  3. `testSettingsLines`: the same instants give:

     | now | Line | Tone |
     |---|---|---|
     | 31 days | `Ważny do 26.12.2026 19:29` | `.normal` |
     | 30 days | `Ważny do 26.12.2026 19:29 — wygasa za 30 dni. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.` | `.warning` |
     | 1 day | `… — wygasa jutro. Wygeneruj …` | `.warning` |
     | 0 days | `… — wygasa dziś. Wygeneruj …` | `.warning` |
     | expired | `Wygasł 26.12.2026 19:29 — pobieranie nie działa. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.` | `.expired` |

  4. `testSnapshotNoticeAndExpiredReason`:
     - `certificateSnapshotNotice` is nil at 31 days;
     - `Certyfikat KSeF wygasa 26.12.2026 19:29 — wybierz nowy w Ustawieniach.` at 30 days and at 0 days;
     - `Certyfikat KSeF wygasł 26.12.2026 19:29 — wybierz nowy w Ustawieniach.` when expired;
     - `expiredCertificateReason(NA)` == `Certyfikat KSeF wygasł 26.12.2026 19:29. Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach.`
  5. `testReadsTheCertificateFile`:
     - the temp file gives `notAfter == NA`;
     - a missing path gives nil;
     - a file containing `x` gives nil.
  6. `testRemindsOncePerThreshold`. Call in sequence, checking after each call:

     | now | Notifications | Check |
     |---|---|---|
     | `2026-11-26T10:00:00Z` | 1 | `("KSeF: certyfikat wkrótce wygaśnie", "Certyfikat KSeF wygasa za 30 dni (26.12.2026 19:29)" + TAIL)`; state text exactly `{"notAfter":"2026-12-26T18:29:26.000Z","threshold":30}\n` with permissions `0o600` |
     | the same again | 1 | |
     | `2026-12-10T10:00:00Z` | 1 | |
     | `2026-12-19T10:00:00Z` | 2 | body `"Certyfikat KSeF wygasa za 7 dni (26.12.2026 19:29)" + TAIL` |
     | `2026-12-20T10:00:00Z` | 2 | |
     | `2026-12-25T10:00:00Z` | 3 | body `"Certyfikat KSeF wygasa jutro (26.12.2026 19:29)" + TAIL` |
     | `2026-12-26T10:00:00Z` | 3 | |
     | `2026-12-26T19:00:00Z` | 3 | |

     The logs contain `certificate reminder sent threshold=30`, `…=7` and `…=1`, once each.
  7. `testAFirstLookAtFiveDaysSendsOneReminder`:
     - `2026-12-21T10:00:00Z` → 1 notification (the 7-day one), state threshold 7;
     - `2026-12-22T10:00:00Z` → still 1;
     - `2026-12-25T10:00:00Z` → 2.
  8. `testAFailedNotificationIsRetriedAtTheNextRun`:
     - at `2026-11-26T10:00:00Z`, `notify` throws `KsefError("Powiadomienia są wyłączone")` → no state file; a log line `could not show the certificate reminder: Powiadomienia są wyłączone`;
     - the same `now` with a working `notify` → 1 notification, state written.
  9. `testANewCertificateStartsOver`: the state file holds `{"notAfter":"2025-01-01T00:00:00.000Z","threshold":1}`. At `2026-11-26T10:00:00Z` → 1 notification, and the state is rewritten to threshold 30 for the new `notAfter`.
  10. `testAnUnreadableStateCountsAsEmpty`: state `garbage` → notified, and the state text is the pinned threshold-30 line.
  11. `testNothingBeyondThirtyDaysOrWithoutACertificate`:
      - at `2026-11-25T10:00:00Z` → no notification and no state file;
      - with a missing certificate path → no notification, no state file, no log line.

  Run `CORE_TESTS` → compile failure.
- [ ] **Step 2: Implement `CertificateExpiry.swift`.**
  - **Day count.** `daysLeft` comes from a Gregorian calendar in `Europe/Warsaw`: `dateComponents([.day], from: startOfDay(now), to: startOfDay(notAfter))`.
  - **`D`.** Built from `warsawDay` (reordered to `DD.MM.YYYY`) and `warsawTime(...).prefix(5)`.
  - **Reminder algorithm:**
    1. Stop unless there is an expiry, it is not expired and `daysLeft <= 30`.
    2. `due = [1, 7, 30].first { daysLeft <= $0 }!`.
    3. Read the state leniently (`try? JSONDecoder` of `{notAfter: String, threshold: Int}`). Stop when `state.notAfter == KsefTime.iso(notAfter) && state.threshold <= due`.
    4. Post. A throw logs and stops.
    5. Write the state with `writePrivately(Data((JSONValue.object([("notAfter", …), ("threshold", .number(Double(due)))]).compact() + "\n").utf8), to: stateURL)`. A throw logs `could not save the certificate reminder: …`.
    6. Log the sent line.
- [ ] **Step 3: Verify.** `GREEN`; `KsefCoreTests` 274.
- [ ] **Step 4: Commit** `feat(core): certificate expiry copy and reminders`.

---

### Task 3: The run names an expired certificate; the snapshot carries the notice

Spec 6.3, 7.4, 7.5. Size: medium. Verified headlessly: fully (fake KSeF, fake clock relative to the certificate's `notAfter`).

**Files:**
- Modify: `widget/Core/Run.swift`, `widget/Core/WidgetSnapshot.swift`, `widget/CoreTests/RunTests.swift`, `widget/CoreTests/WidgetSnapshotTests.swift`

**Interfaces:**
- Consumes: Task 2's `certificateExpiry(certificateURL:now:)`, `certificateSnapshotNotice`, `expiredCertificateReason`.
- Produces:
  ```swift
  struct WidgetSnapshot { …; let certificateNotice: String? }   // new last field
  func buildSnapshot(status:reason:failureKey:invoices:now:yearSummary: YearSummaryLine? = nil, certificateNotice: String? = nil) -> WidgetSnapshot
  ```
  Snapshot JSON: `"certificateNotice": "<text>"` after `"yearSummary"`, omitted when nil.

- [ ] **Step 1: Write the failing tests.**
  - **Rig changes.** `RunTests.rig` gains `start: Date = START`, used for `FakeClock(start)`. A helper `certificateNotAfter() throws -> Date` returns `try XCTUnwrap(Certificate(pem: String(contentsOf: files.certificateURL, encoding: .utf8)).notAfter)`. The snapshot is read with `jsonObject`.
  1. `testACertificateCloseToExpiryPutsTheNoticeInTheSnapshot`: `NA = certificateNotAfter()`, `rig(start: NA.addingTimeInterval(-10 * 86_400))`.
     - The status is complete.
     - `snapshot["certificateNotice"] as? String == certificateSnapshotNotice(certificateExpiry(notAfter: NA, now: <rig clock at the end>))!`, which starts with `Certyfikat KSeF wygasa `.
     - `notifications` is empty: the run never reminds.
  2. `testAFreshCertificateWritesNoNotice`: the default rig → the snapshot has no `certificateNotice` key.
  3. `testALoginRejectedAfterExpiryNamesTheExpiredCertificate`: `rig(start: NA + 3600 s, authStatus: FakeAuthStatus(code: 460, description: "Uwierzytelnianie zakończone niepowodzeniem z powodu błędu certyfikatu", details: ["Nieważny certyfikat."]))`.
     - The status is failed, and `reason == expiredCertificateReason(NA)`.
     - One notification: `("KSeF: błąd pobierania faktur", expiredCertificateReason(NA))`.
     - A log line starts with `login failed with an expired certificate: Uwierzytelnienie w KSeF nieudane (kod 460`.
     - The snapshot's `certificateNotice` starts with `Certyfikat KSeF wygasł `.
  4. `testAnExpiredCertificateKsefStillAcceptsKeepsFetching`: `rig(start: NA + 3600 s, invoices: [fakeInvoice(1)])` → complete, saved 1.
  5. `testADryRunNamesAnExpiredCertificate`: the same 460 rig with `dryRun: true` → `connectionCheckResult(summary).text == "Błąd: " + expiredCertificateReason(NA)`.
  6. `WidgetSnapshotTests.testWritesTheCertificateNoticeLast`: `buildSnapshot(…, now: instant("2026-11-26T13:00:00Z"), yearSummary: YearSummaryLine(text: "2026 netto · wydatki 43,60 PLN · przychody 0,00 PLN", warning: false), certificateNotice: "Certyfikat KSeF wygasa 26.12.2026 19:29 — wybierz nowy w Ustawieniach.")`. The written text ends exactly with:
     ```
       "yearSummary": {
         "text": "2026 netto · wydatki 43,60 PLN · przychody 0,00 PLN",
         "warning": false
       },
       "certificateNotice": "Certyfikat KSeF wygasa 26.12.2026 19:29 — wybierz nowy w Ustawieniach."
     }
     ```
     plus one newline. `testWritesTheTypeScriptBytes` stays unchanged.

  Run `CORE_TESTS` → failures.
- [ ] **Step 2: Implement.**
  - In `run()`, wrap only the `authenticate(...)` call. On a throw, if `credentials.certificate.notAfter` is set and `now() >= notAfter`, log the pinned line and throw `KsefError(expiredCertificateReason(notAfter))`; otherwise rethrow.
  - At the end, pass `certificateNotice: certificateExpiry(certificateURL: options.certificateURL, now: finishedAt).flatMap(certificateSnapshotNotice)` to `buildSnapshot`.
  - `reportSetupFailure` is unchanged.
- [ ] **Step 3: Verify.** All earlier `RunTests` pass unchanged. `GREEN`; `KsefCoreTests` 280.
- [ ] **Step 4: Commit** `feat(core): name an expired certificate and write the expiry notice into the snapshot`.

---

### Task 4: The widget banner

Spec 7.5. Size: small. Verified headlessly: model rules and PNG renders. The real widget host is left for the owner.

**Files:**
- Modify: `widget/Shared/Snapshot.swift`, `widget/Shared/WidgetModel.swift`, `widget/Tests/Fixtures.swift`, `widget/Tests/SnapshotTests.swift`, `widget/Tests/WidgetModelTests.swift`, `widget/Tests/RenderTests.swift`

**Interfaces:**
- Produces: `struct Snapshot { …; var certificateNotice: String? }` (`var`, so the memberwise init defaults it to nil and `Decodable` still decodes it). `Fixtures.snapshot(…, certificateNotice: String? = nil)`.

- [ ] **Step 1: Write the failing tests.** Let `NOTICE = "Certyfikat KSeF wygasa 26.12.2026 19:29 — wybierz nowy w Ustawieniach."`.
  - `SnapshotTests.testDecodesTheCertificateNotice`: `contractJSON` with `,\n  "certificateNotice": "<NOTICE>"` inserted after the `invoices` array → decoded `certificateNotice == NOTICE`. The unchanged `contractJSON` → nil.
  - `WidgetModelTests.testCertificateNoticeIsTheLowestBanner`: with the notice,
    - complete and fresh → `Banner(text: NOTICE, tone: .warning)`;
    - `.partial` → the partial banner;
    - `.failed` (reason `x`) → `Błąd pobierania: x`;
    - stale (`now` = updatedAt + 4 h) → the stale banner.
  - `WidgetModelTests.testRowLimitWithACertificateNotice`: the notice alone → medium 2; the notice plus a year summary → medium 1; large 8.
  - `RenderTests` (new):
    - `medium-certificate` (3 invoices, notice);
    - `medium-certificate-dark`;
    - `medium-certificate-summary` (notice plus the plain summary of `testRenderMediumSummary`);
    - `large-certificate-summary` (8 invoices, both).

  Run `WIDGET_TESTS` → compile failure.
- [ ] **Step 2: Implement.** In `WidgetModel.make`, after the partial branch: `else if let notice = snapshot.certificateNotice { banner = Banner(text: notice, tone: .warning) }`. Nothing else in the view changes.
- [ ] **Step 3: Verify and render.** `mkdir -p widget/build/renders`, then `TEST_RUNNER_WIDGET_RENDER_DIR="$PWD/widget/build/renders"` + `WIDGET_TESTS` → `** TEST SUCCEEDED **`, `KsefWidgetTests` 53. Open the four new PNGs and check:
  - the orange banner text is complete (two lines at most);
  - `medium-certificate-summary` shows exactly one invoice row and the footer, with nothing clipped at the bottom.

  The earlier PNGs are unchanged. `GREEN`.
- [ ] **Step 4: Commit** `feat(widget): certificate expiry banner`. List the PNG paths in your report.

---

### Task 5: The menu shows the widget's data; the shell sends reminders

Spec 6.1, 7.1, 7.3. Size: medium. Verified headlessly:
- the menu model (all states, hostile titles) by `KsefAppTests`;
- the shell compiles inside `KsefAppTests`.

Left for the owner: the real menu's look and clicks.

**Files:**
- Create: `widget/App/InvoiceMenu.swift` (imports `Foundation` only), `widget/AppTests/InvoiceMenuTests.swift`
- Modify: `widget/project.yml`, `widget/App/StatusMenu.swift`, `widget/App/AppDelegate.swift`, `widget/App/AppModel.swift`

**Interfaces:**
- Consumes: `Snapshot`, `SnapshotFile.load(from:)`, `SnapshotLoadError`, `WidgetModel`, `KsefLink` (Shared); `certificateExpiry(certificateURL:now:)`, `certificateMenuLine`, `remindCertificateExpiry`, `AppPaths.certificateReminder` (Task 2).
- Produces:
  ```swift
  struct InvoiceMenu: Equatable {
      struct Line: Equatable { let text: String; let warning: Bool }
      struct Row: Equatable { let title: String; let url: URL? }
      let banner: String?
      let summary: Line?
      let rows: [Row]
      let emptyText: String?
      /// `statusLineShowsOutcome`: the status line is `Ostatnio … — <outcome>` (MenuState .idle with a snapshot).
      static func make(_ result: Result<Snapshot, SnapshotLoadError>, now: Date, statusLineShowsOutcome: Bool) -> InvoiceMenu
  }
  func menuInvoiceTitle(seller: String, amount: String, date: String) -> String
  struct MenuContent { …existing…; let certificateLine: String?; let invoices: InvoiceMenu }
  StatusMenu.init(content:fetchNow:openSettings:openInvoiceFolder:openInvoice: @escaping (URL) -> Void)
  ```

- [ ] **Step 1: Compile the shell in the app tests.** In `widget/project.yml`:
  - `KsefWidget` sources become `[App, Shared/KsefLink.swift, Shared/Snapshot.swift, Shared/WidgetModel.swift]`.
  - `KsefAppTests` sources become `- path: App` with `excludes: ["main.swift"]`, plus `Shared/KsefLink.swift`, `Shared/Snapshot.swift`, `Shared/WidgetModel.swift`, and the `AppTests` folder.

  Regenerate, then run `APP_TESTS` → `** TEST SUCCEEDED **` (7 tests). If the bundle cannot link a framework the shell uses, fall back: add only `App/InvoiceMenu.swift` and `App/StatusMenu.swift` instead of the whole folder, and say so in your report.
- [ ] **Step 2: Write the failing tests** (`InvoiceMenuTests`). A private helper builds a `Snapshot` with these defaults:
  - `updatedAt` 2026-11-26T13:00:41.123Z, status complete, today 2026-11-26, `savedToday` 0;
  - a given list of `(seller, amount, issueDate, viewUrl)`;
  - an optional `yearSummary` and `certificateNotice`;
  - `NOW` = 2026-11-26T13:20:00Z.

  The tests:
  1. `testRowTitles`: seller `Acme Sp. z o.o.`, amount `1230,00 PLN`, date `2026-11-26`, URL `https://qr.ksef.mf.gov.pl/invoice/1111111111/26-11-2026/h` → row `("\u{2068}Acme Sp. z o.o.\u{2069} — 1230,00 PLN — 26.11", that URL)`.
  2. `testLongSellerIsCutAtFortyCharacters`: seller `Bardzo Długa Nazwa Sprzedawcy Spółka z ograniczoną odpowiedzialnością` → the title starts with `"\u{2068}" + String(seller.prefix(39)) + "…\u{2069} — "`.
  3. `testHostileSellerCannotReorderOrBreakTheTitle`: seller `"\u{202E}LTR\u{2066}x\u{2069}\nline2\t**b** [y](https://e.example)"` → title `"\u{2068}LTRx line2 **b** [y](https://e.example)\u{2069} — 1,00 PLN — 26.11"`. The title contains no `\n` or `\t`, and exactly one U+2068 and one U+2069.
  4. `testDisallowedLinkHasNoUrl`: `viewUrl` `https://evil.example/x` → `url == nil`.
  5. `testMissingSnapshotShowsNothing`: `.failure(.missing)` with either flag → `InvoiceMenu(banner: nil, summary: nil, rows: [], emptyText: nil)`.
  6. `testUnreadableSnapshotShowsTheWidgetMessage`: `.failure(.unreadable("bad"))` with either flag → `banner == "Nie można odczytać danych widżetu: bad"`.
  7. `testStaleBannerShowsWithAnyStatusLine`: `now` = updatedAt + 4 h → `banner == "Dane nieaktualne — ostatnia aktualizacja 26.11 14:00"` for both flags; the rows are still listed.
  8. `testFailedAndPartialBannersOnlyWithoutTheOutcomeLine`:
     - `.failed` with reason `X`, fresh: flag true → nil; flag false → `Błąd pobierania: X`;
     - `.partial`: flag true → nil; flag false → `Pobrano częściowo — reszta przy następnym uruchomieniu.`
  9. `testTheCertificateNoticeIsNeverAMenuBanner`: complete and fresh with a `certificateNotice` → `banner == nil` for both flags.
  10. `testSummaryAndEmptyText`:
      - `yearSummary (text: "2026 netto · wydatki 1230,00 PLN · przychody 0,00 PLN", warning: true)` → `summary == Line(text: same, warning: true)`;
      - no invoices with status complete → `emptyText == "Brak zapisanych faktur."`;
      - `.failed` with no invoices → `emptyText == nil`.

  Run `APP_TESTS` → compile failure.
- [ ] **Step 3: Implement `InvoiceMenu.swift`.**
  - `make` maps `WidgetModel.make(result, now:)`: rows → `Row(title: menuInvoiceTitle(seller:amount:date:), url: row.url)`, footer → `summary`, `emptyText`.
  - **Banner.**
    - `.failure(.missing)` → nil.
    - `.failure(.unreadable)` → `model.banner?.text`.
    - On success:
      - stale (`now >= updatedAt + WidgetModel.staleAfter`) → `model.banner?.text`;
      - else failed or partial → `statusLineShowsOutcome ? nil : model.banner?.text`;
      - else nil.
  - `menuInvoiceTitle` sanitises as pinned in Global Constraints, using `unicodeScalars` and `Character` counts.
- [ ] **Step 4: Wire the shell.**
  - **`AppDelegate`.**
    - The body of the loop in `application(_:open:)` moves into `private func openLink(_ url: URL)`; the loop calls it, and `StatusMenu`'s `openInvoice` calls it too.
    - `menuContent()` computes `displayed` as today. It adds `certificateLine: state.isConfigured ? certificateExpiry(certificateURL: model.paths.certificate, now: Date()).flatMap(certificateMenuLine) : nil` and `invoices: InvoiceMenu.make(SnapshotFile.load(from: model.paths.snapshot), now: Date(), statusLineShowsOutcome: <displayed is .idle(.some)>)`.
  - **`StatusMenu.menuNeedsUpdate`** builds the items in the order of spec 7.1:
    - certificate line: enabled, action opens settings, image `NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)`;
    - banner: disabled, same image;
    - summary: disabled, image only when `warning`;
    - separator, then the rows;
    - empty text: disabled;
    - the existing items.

    A row item has `representedObject = url`, a target/action calling `openInvoice`, and `isEnabled = url != nil`. The second separator group is omitted when there are no rows and no empty text. Titles go only through `NSMenuItem(title:…)`.
  - **`AppModel.fetch`**, right after `WidgetCenter.shared.reloadTimelines(…)`: `await remindCertificateExpiry(certificateURL: paths.certificate, stateURL: paths.certificateReminder, now: Date(), notify: { try await Notifier.post($0, $1) }, log: { logger.notice("\($0, privacy: .public)") })`.
- [ ] **Step 5: Verify.** `APP_TESTS` → `** TEST SUCCEEDED **`, `KsefAppTests` 17; this also compiles the shell. `grep -n "attributedTitle" widget/App` → no output. `GREEN`.
- [ ] **Step 6: Commit** `feat(app): show the widget's invoices and summary in the menu; certificate reminders after each run`.

---

### Task 6: The certificate line in the settings window

Spec 7.3. Size: small. Verified headlessly: PNG renders. Left for the owner: the line with their real certificate.

**Files:**
- Modify: `widget/App/SettingsView.swift`, `widget/App/SettingsWindow.swift`, `widget/AppTests/SettingsRenderTests.swift`

**Interfaces:**
- Consumes: `CertificateLine`, `CertificateTone`, `certificateExpiry(certificateURL:now:)`, `certificateSettingsLine` (Task 2).
- Produces: `SettingsForm` gains `var certificateLine: CertificateLine?` (after `keyName`).

- [ ] **Step 1: Write the failing renders.**
  - `SettingsRenderTests.form(...)` gains `certificateLine: CertificateLine? = nil`.
  - New renders (`stored: true`, `nip: "5265877635"`):
    - `settings-certificate-warning`: `CertificateLine(text: "Ważny do 26.12.2026 19:29 — wygasa za 12 dni. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.", tone: .warning)`;
    - `settings-certificate-warning-dark`: the same in dark;
    - `settings-certificate-expired`: `CertificateLine(text: "Wygasł 26.12.2026 19:29 — pobieranie nie działa. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.", tone: .expired)`.

  Run `APP_TESTS` → compile failure.
- [ ] **Step 2: Implement.**
  - **`SettingsView`.** The certificate row's content becomes a `VStack(alignment: .leading, spacing: 4)` of `fileRow(...)` and, when a line is set, `Text(verbatim: line.text)` with `.font(.caption)`, `.fixedSize(horizontal: false, vertical: true)` and `.foregroundStyle`: `.secondary` (normal), `.orange` (warning), `.red` (expired).
  - **`SettingsWindow`:**
    - `makeForm` sets `certificateLine: certificateExpiry(certificateURL: app.paths.certificate, now: Date()).map(certificateSettingsLine)`;
    - `chooseFile(certificate: true)` sets it from the chosen URL (nil when unreadable);
    - after a successful save that included credentials, it recomputes it from `app.paths.certificate`.
- [ ] **Step 3: Verify and render.** `mkdir -p widget/build/renders`, then `TEST_RUNNER_SETTINGS_RENDER_DIR="$PWD/widget/build/renders"` + `APP_TESTS` → `** TEST SUCCEEDED **`, `KsefAppTests` 20. Open the three new PNGs:
  - the line wraps under the certificate row without clipping;
  - orange and red are legible in light and dark.

  `GREEN`.
- [ ] **Step 4: Commit** `feat(app): certificate validity in the settings window`. List the PNG paths.

---

### Task 7: Docs, TEST login check and the single app build

Spec 10. Size: small. Verified headlessly: one ad-hoc build, its signature checks and the `pluginkit` filter; one TEST login.

**Files:**
- Modify: `README.md`, `AGENTS.md`

- [ ] **Step 1: README.**
  - **"Running":** the menu now shows, under the status line:
    - the certificate line (from 30 days before expiry; clicking opens the settings);
    - a banner when the snapshot is unreadable or stale, or when a failure or partial run is not already in the status line;
    - the year summary line;
    - the latest invoices (up to 8, each opening its KSeF page);
    - then the existing items.
  - **"Desktop widget":** add the certificate banner (lowest priority, orange) to the banner list, and say that a medium widget with the summary then shows one row.
  - **New section "Certificate expiry"**, after "Desktop widget":
    - the 30/7/1-day notifications, each sent once per certificate and remembered in `certificate-reminder.json` in the app folder;
    - where the state is shown, with the exact copy of spec 7.3;
    - after expiry, the run fails with `Certyfikat KSeF wygasł …` once KSeF refuses the login;
    - renewal: get a new certificate in Aplikacja Podatnika KSeF, choose it in **Ustawienia…**, press **Zapisz**, then **Sprawdź połączenie**; the widget banner goes at the next run.
  - **"Troubleshooting":** `Certyfikat KSeF wygasł …` → renew as above.
  - **New section "After updating to the menu and certificate reminder"**, after "After updating to the year summary": spec section 10, items 1–3.
  - Add the new spec to the design links.
- [ ] **Step 2: AGENTS.md.**
  - First paragraph: one sentence each on the menu showing the snapshot's invoices and summary, and on certificate expiry reminders. Add the new spec to the design list.
  - "State": `certificate-reminder.json` (0600) in the app folder.
- [ ] **Step 3: Pre-build checks.**
  - `git status --short` → only `README.md` and `AGENTS.md`.
  - `git grep -n <your login name>` → nothing; `git grep -nE "DEVELOPMENT_TEAM|Developer ID Application:"` → nothing.
  - The import check prints the four modules.
  - `GREEN` with counts `KsefCoreTests` 280, `KsefWidgetTests` 53, `KsefAppTests` 20, E2E builds.
- [ ] **Step 4: One TEST login.** Check `TZ=Europe/Warsaw date` (not 16:00–18:00). Then `xcodebuild … -scheme KsefE2ETests test -only-testing:KsefE2ETests/AuthE2ETests` → `** TEST SUCCEEDED **`. This proves that `Certificate` still signs and logs in with RSA and EC after the `notAfter` change.
- [ ] **Step 5: Build the app, once.** Run `scripts/build-app.sh` (no arguments) and read the whole output. Expect:
  - no warning lines in `widget/` sources;
  - `hardened runtime present and no get-task-allow in the app and the extension`;
  - a designated requirement containing `cdhash`;
  - `built … (not installed)`.

  Then run the two `pluginkit` checks of Global Constraints. Do not open, launch or copy the built app.
- [ ] **Step 6: Commit** `docs: menu contents, certificate expiry and owner checks`.

---

## Done when

- `KsefCoreTests` 280, `KsefWidgetTests` 53 and `KsefAppTests` 20 pass offline. `KsefE2ETests` compiles, and `AuthE2ETests` passed once on TEST.
- The 4 widget PNGs (Task 4) and 3 settings PNGs (Task 6) were looked at, and their paths reported.
- The app was built exactly once (Task 7), not installed and not launched. The filtered `pluginkit` check prints `0`.
- Nothing personal is tracked, `git status` is clean, and `widget/CoreTests/Fixtures/` is unchanged.

## Verifiable headlessly vs left for the owner

| Task | Implementer verifies | Owner verifies after `scripts/build-app.sh --install` (spec 10) |
|---|---|---|
| 1–3 | parsing, day counts, copy, reminder memory, run failure wording, snapshot bytes; one TEST login | the real certificate's date in the settings window; the 30-day notification when it comes (item 2) |
| 4 | widget rules, PNG renders | the banner in the real widget, light and dark (item 2) |
| 5 | menu model in every state, hostile titles, shell compiles | the real menu: summary line, invoices, clicks open KSeF pages (item 1); real seller names read well (item 3) |
| 6 | settings renders | the line with their certificate (item 2) |
| 7 | docs, one ad-hoc build, no registration left | — |
