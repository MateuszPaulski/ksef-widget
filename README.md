# ksef-daily-fetch

## What it does

The owner is a Polish sole proprietor whose purchase invoices now arrive through KSeF (Krajowy System e-Faktur, API 2.0) instead of e-mail. Nobody announces a new invoice there, and the legal date of receipt is the date KSeF assigns its number. `KSeF.app` is a macOS menu-bar app that, every hour, authenticates with a KSeF certificate, pulls every purchase invoice that is new since the last run, and saves each original XML byte for byte into an invoice folder (default `~/Documents/KSeF`). It uses the KSeF metadata query with a high-water mark checkpoint and downloads invoices one by one, so nothing is lost and nothing is fetched twice. A native macOS desktop widget, embedded in the same app, shows the newest saved invoices from a snapshot file that the app rewrites after a run (the one exception is described under "Where things live").

After a run that found something, the owner gets one macOS notification, for example `KSeF: 2 nowe faktury` with a body like `Acme Sp. z o.o.: 1230,00 PLN; Beta S.A.: 53,63 EUR`, and a section appended to `reports/YYYY-MM-DD.md` in the invoice folder: for each invoice the seller, NIP, invoice number, gross amount with currency, issue date, a link to view it in KSeF and the KSeF number. A run with nothing new is silent. A partial or failed run notifies with the reason and appends it to the day's report; a failure that repeats the previous run's failure on the same day notifies only once, but the report and the widget still show it, so a failure is never silent. The one thing the app cannot do is announce that it is not running: then only the widget's stale banner shows it.

The widget also shows a one-line summary of the current year at the bottom: net expenses (purchase invoices) and net incomes (sales invoices). To get it, the app also reads the metadata of the owner's sales invoices from KSeF every hour and keeps a ledger of the previous and the current year in the invoice folder. Sales invoices are never notified or reported; their XML is stored quietly, after everything else (see Running). The menu item **Podsumowanie…** opens a window with the same data by month and by counterparty, and with VAT and ryczałt estimates (see Podsumowanie). What the summary line covers, and what it does not:

- Only invoices that are present in KSeF: an invoice issued outside KSeF, or before KSeF applied, is not in it.
- Net amounts, by issue date, for the current calendar year in Europe/Warsaw time. Gross amounts and VAT are not summed.
- PLN is always shown; every other currency is listed separately (`+ <kwota> EUR`) and never converted. A currency whose sum is zero is not listed.
- Correcting invoices count with the sign KSeF reports for them.
- Advance and settlement invoices may count twice, if the issuer entered the full value on both; KSeF's documentation does not say how it fills the net amount for them, so compare the totals with the owner's own books.
- The first run after updating to the summary window rebuilds the ledger from 1 January of the previous year, so until it completes the line shows `podsumowanie w przygotowaniu` (see Running). `stan na …` means the last refresh did not complete (see Desktop widget).
- The first run of a new year also records the invoices stored late on 31 December, after the old year's last run (`syncLedger()`, `LedgerTests.testResumesFromAPreviousYearCheckpointAfterNewYear`).

Everything is set up in a settings window, with no terminal, no Node and no `config.json`.

Design: `docs/superpowers/specs/2026-11-26-ksef-swift-app-design.md` (the app), `docs/superpowers/specs/2026-11-26-ksef-daily-fetch-design.md` (the fetcher rules the app ports), `docs/superpowers/specs/2026-11-26-ksef-desktop-widget-design.md` (the widget) and `docs/superpowers/specs/2026-11-27-ksef-year-summary-and-fallback-removal-design.md` (the year summary) and `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md` (menu, credential validity, month breakdown and tax estimates); decisions: `ADR.md`.

## Requirements

- macOS 14 or newer on Apple Silicon (built and tested on macOS 27).
- Xcode (the command-line `xcodebuild`) and `brew install xcodegen`.

## Get a KSeF certificate

In Aplikacja Podatnika KSeF (`https://ap.ksef.mf.gov.pl`): log in, open the certificates section, request a certificate of type **Authentication** (*uwierzytelnianie*), choose a strong private-key password, then download the certificate (`.crt`) and the private key (`.key`). Menu names are approximate and may differ. The password cannot be recovered, so keep it in a password manager as well.

The files are expected to be a PEM certificate and an encrypted PKCS#8 private key (`-----BEGIN ENCRYPTED PRIVATE KEY-----`), RSA 2048 or EC P-256. The app reads PBES2 with PBKDF2 (HMAC-SHA1, SHA224, SHA256, SHA384 or SHA512) and AES-128/192/256-CBC; anything else is rejected at **Zapisz** with the algorithm named.

A KSeF certificate has no permission scope (ADR-0002): whoever holds the key file and its password can act with the owner's full KSeF rights, including issuing invoices. Keep the original files in a safe place, and the password in a password manager. If the Mac is lost or the files leak, revoke the certificate in Aplikacja Podatnika.

## Build and install

```sh
scripts/build-app.sh --install
```

This always builds `KSeF.app` clean, ad hoc (no Apple account needed), verifies the signature and checks that the app and its widget extension have the hardened runtime and no `get-task-allow` entitlement, and that their entitlements are exactly the expected ones (none on the app, the content of `widget/Extension/Extension.entitlements` on the extension, compared as normalised plists, so the check holds for any signature; it stops otherwise), keeps the installed copy as `~/Applications/KSeF-previous.zip` (`keep_previous()` in `scripts/install-app.zsh`, right before the old copy is removed), copies the new one to `~/Applications`, unregisters the build copy so only one copy is known to macOS, and opens it; it also removes `~/Applications/KsefWidget.app`, the earlier widget-only copy that shares the bundle identifier. Without `--install` it only builds, verifies and prints the signature's designated requirement (`cdhash` means ad hoc). The build copy stays in `widget/build/Build/Products/Release/KSeF.app`.

With a Developer ID certificate the script can re-sign the app, so macOS recognises it across rebuilds:

```sh
scripts/build-app.sh --install "<signing identity: full name or SHA-1>"
```

The identity is never stored anywhere; `security find-identity -v -p codesigning` lists the ones on the Mac. Never sign this personal app with an employer's or a client's signing identity. What changes (ADR-0012): ad hoc, after every rebuild expect one Keychain prompt for the key password (type the login password, choose **Always Allow**) and one Documents-folder prompt at the next launch; with a Developer ID signature macOS keeps both answers. Everything works either way.

The first launch after every ad-hoc rebuild asks once for Keychain access to the key password; allow it.

The menu's last disabled line and the settings window's footer show `Wersja 1.0 (<build>)` (`versionLine()`, `ShellTests.testVersionLine`). `<build>` is `git describe --always --dirty` of the checkout the build came from (`-dirty` means uncommitted changes) and `dev` for a build that did not come from `scripts/build-app.sh`. The script passes it as `KSEF_BUILD`, which `widget/App/Info.plist` stores under the key `KSeFBuild`; it also passes the commit count as the build number (`CFBundleVersion`), which must stay numeric, so the string cannot go there. The stamp and the entitlements check are exercised only by the script's own build (and a stand-in run of the check), not by a unit test.

Going back to the previous version: quit KSeF, then

```sh
rm -rf ~/Applications/KSeF.app
ditto -x -k ~/Applications/KSeF-previous.zip ~/Applications
open ~/Applications/KSeF.app
```

The zip holds only the copy that was installed before the latest `--install`, so installing twice replaces it with the first install's result. The restored copy keeps its own ad-hoc signature, so expect the Keychain prompt once more.

What the previous version does with a folder the new one has used: it has no format check, so it reads the folder and keeps working, nothing is lost or announced twice, and its own year line stays correct. Invoices that arrive meanwhile are written in the old shape (no counterparty, no hash) and its `ledger-state.json` loses `since`. After returning to the new version the first complete run moves the ledger aside again (`ledger-v1-2.jsonl`, `ledger-state-v1-2.json`) and rebuilds it from 1 January of the previous year, at the same query cost as the first upgrade (17 to 19), which restores the names, the links, the previous year and the sales XML that were missing (`RunTests.testAnOlderBuildThatWroteIntoAVersionTwoFolderIsRebuiltWithNamesAndSalesXml`, `testAVersionTwoFolderWhoseLedgerStateLostSinceIsRebuiltOnce`; the old build's reading of the new lines is `LedgerTests.testTheV1ShapedReaderStillDecodesV2LedgerLinesAndState`).

## Set up

On first launch the settings window opens by itself (later: menu-bar icon, **Ustawienia…**). Fill in:

- **NIP**: the owner's 10-digit NIP (checksum is verified).
- **Certyfikat (.crt)** and **Klucz prywatny (.key)**: choose the two files with **Wybierz…** (**Zmień…** once chosen).
- **Hasło klucza**: the key password.
- **Środowisko**: `Produkcja` for real invoices (`Test` and `Demo` exist for experiments).
- **Pobieraj faktury od**: the first sync starts at this date, so use the date from which the owner wants invoices.
- **Folder faktur**: default `~/Documents/KSeF`. Changing it does not move files: in the new folder fetching starts again from the start date.
- **Rozliczenie VAT**: `Miesięcznie` or `Kwartalnie`, the owner's VAT period. The estimates in the Podsumowanie window use it for both VAT and ryczałt; left unset it counts as monthly (`loadSummary()`; not pinned by a test), and the cards follow the choice (`SummaryTests.testMonthlyCards`, `testQuarterlyCards`; `SettingsTests.testSavesTheEstimateKeysOnlyWhenSet`).
- **Stawka ryczałtu (%)**: the owner's ryczałt rate. It accepts `12`, `8,5`, `8.5`, `12 %` or nothing, one decimal at most, from 0,1 to 100; anything else is refused with `Stawka ryczałtu: wpisz liczbę od 0,1 do 100, np. 12 lub 8,5.` (`ryczaltRatePermille(fromText:)`, `SettingsTests.testParsesTheRateField`, `testRejectsAnInvalidEstimateSetting`). Without a rate the estimates show `Ryczałt: ustaw stawkę w Ustawieniach, aby zobaczyć szacunek.` (`SummaryTests.testNoRate`). The two fields are optional, and changing only them keeps the connection check (`SettingsSaveTests.testCarriesTheEstimateSettingsAndKeepsVerified`, `SettingsRenderTests.testRenderEstimateSettings`).

Press **Zapisz**. It checks the key against the certificate (a wrong password, a mismatched pair or an unsupported algorithm is shown in the window and nothing is stored), copies both files into the app's own folder, stores the password in the login Keychain and writes the settings. On success it shows `Zapisano.`, or `Zapisano. Teraz naciśnij „Sprawdź połączenie”.` while the connection has not been checked since the last change. Saving also asks macOS for permission to show notifications; allow it.

Then:

1. **Wyślij testowe powiadomienie**: a banner `KSeF: test powiadomienia` appears. If nothing appears, allow notifications for KSeF in System Settings, Notifications, and repeat. While they are off, the menu shows `Powiadomienia są wyłączone — włącz je w Ustawieniach systemowych` and the settings window shows `Powiadomienia: wyłączone — włącz je w Ustawieniach systemowych › Powiadomienia`.
2. **Sprawdź połączenie**: logs in to KSeF with the saved settings, lists the first window of invoices and writes and notifies nothing. Expected result: `Połączenie działa. Faktury w pierwszym oknie: N, jeszcze niezapisane: M.` Fetching starts only after a successful check; changing NIP, environment or the credentials requires a new check. Typical errors (shown as `Błąd: …`, in red):
   - `Nie można odczytać klucza prywatnego (złe hasło lub format)`: wrong key password, or the key is not an encrypted PKCS#8 PEM.
   - `Nieobsługiwany algorytm szyfrowania klucza`: the key uses an encryption algorithm the app cannot read; the message names its OID.
   - `Klucz prywatny nie pasuje do certyfikatu`: the `.crt` and `.key` files do not belong together.
   - `Brak hasła klucza w Pęku kluczy`: the Keychain item does not exist (for example it was deleted); choose both files again, type the password and press **Zapisz**.
   - `Uwierzytelnienie w KSeF nieudane (kod …)`: KSeF rejected the certificate; the message carries KSeF's own reason.
3. **Uruchamiaj przy logowaniu**: starts the app at login. If macOS asks for approval, the window shows how (**Otwórz ustawienia logowania**).

Where things live (the widget can read only the snapshot, the last item):

- `~/Library/Application Support/local.ksef-daily-fetch.KsefWidget/`, folder mode 0700: `settings.json`, `announced.json` (the announce mark: `{"dataDir", "indexLines"}`, how many raw lines of that folder's `index.jsonl` (duplicates included) have been announced; see Running), `credential-reminder.json` (`{"fingerprint", "threshold"}`: the last expiry reminder that was shown, see Credential expiry), `estimate-exclusions.json` (`{"excluded": [<KSeF numbers>]}`, the purchase invoices the owner left out of the estimates, see Podsumowanie), `ksef-auth.crt` and `ksef-auth.key` (still encrypted), mode 0600.
- Login Keychain: one item, service `local.ksef-daily-fetch.KsefWidget`, account `key-password`, label `KSeF — hasło klucza prywatnego`.
- The invoice folder: `state.json` (checkpoint), `index.jsonl` (one line per saved invoice, also the dedup set), `invoices/YYYY/MM/<ksefNumber>.xml` and `reports/YYYY-MM-DD.md`, plus the year summary's files: `ledger.jsonl` (append-only, one line per purchase or sales invoice with its KSeF number, side, issue date, type, currency, net, gross and VAT amounts and, since format 2, the storage date, invoice number, invoice hash and the counterparty: `counterpartyType`, `counterpartyId`, `counterpartyName`; `LedgerTests.testWritesTheLinePinnedInTheSpec`, `testASalesLineCarriesTheBuyer`) and `ledger-state.json` (the checkpoint of each side, the time of the last complete refresh, `since`, the first year the ledger covers, and the `skipped` invoices, see Desktop widget; `LedgerTests.testSinceFollowsCompleteAtAndSurvivesRewrites`). Sales invoice XML lives in `sales/YYYY/MM/<ksefNumber>.xml`, bytes as KSeF returned them, with one line per file in the append-only `sales-index.jsonl` (`ksefNumber`, `invoiceNumber`, `issueDate`, `buyerType`, `buyerId`, `buyerName`, `grossAmount`, `currency`, `permanentStorageDate`, `invoiceHash`, `file`, `savedAt`; `SalesSyncTests.testSalesIndexLoadsItsExactShape`, `testDownloadsMissingSalesOldestFirst`). The app adds `identity.json` (`{"nip", "environment", "formatVersion"}`): a folder belongs to one NIP and environment, and a run or a check against another is refused with `Folder faktur zawiera dane innego podatnika lub środowiska`; a folder without the file is adopted: a new one starts at format 2, and one that already holds `ledger.jsonl` or `ledger-state.json` is marked format 1 (no `formatVersion`), so that its ledger is rebuilt at the next complete run (`FolderIdentityTests.testAFolderWithLedgerFilesButNoMarkerIsStampedVersionOne`, `RunTests.testAFolderWithLedgerFilesAndNoIdentityIsRebuiltOnce`). `formatVersion` is 2 for this version and missing (meaning 1) before it; a folder with a higher number is refused with `Folder faktur zapisała nowsza wersja aplikacji (format N) — zaktualizuj aplikację.` (`checkDataFolder()`, `FolderIdentityTests.testFormatVersionMissingIsOne`, `testANewerFolderIsRefused`, `testTheMarkerWritesVersionTwo`). The upgrade run leaves `ledger-v1.jsonl` and `ledger-state-v1.json` beside the new ledger files (`-2`, `-3` when a name is taken): backups of the old ledger that nothing reads, safe to delete once the summary is right (`RunTests.testTheUpgradeRenamesAndRebuildsFromThePreviousYear`, `testABackupNameInUseGetsASuffix`). The state file is moved first, so a crash between the two renames leaves a ledger without a state, which reads as `w przygotowaniu`; the next run moves the ledger to the backup name that matches the state (`RunTests.testACrashBetweenTheTwoRenamesStillRebuildsAndKeepsTheBackupNamesTogether`). The hourly download cap and the sales XML are described under Running.
- `~/Library/Application Support/ksef-daily-fetch/widget.json` (folder mode 0700, file mode 0600; `WidgetSnapshotTests.testTheSnapshotIsPrivate`, `testAnExistingSnapshotFolderBecomesPrivate`): the widget snapshot, rewritten by every run except one stopped by a quit during the download (a quit during the year summary of an otherwise completed run still rewrites it). Besides the invoices it carries the seller's NIP and, from 30 days before the certificate expires, a credential notice. Seller names go through `displayText()` before they are written, so a name cannot hide text or change the order of what stands beside it: control characters, U+2028 and U+2029 become spaces, bidirectional marks are removed, the result is trimmed and cut to 200 characters (`DisplayTextTests.testDisplayTextRules`, `WidgetSnapshotTests.testWritesTheCredentialNoticeAndSellerNipLast`). The widget, which never loads `KsefCore`, reads the same fields, and the contract between the writer and the widget's decoder is tested in `ContractTests.testTheWidgetDecodesWhatTheWriterWrites` and `testTheWidgetStillDecodesTheFrozenSnapshot`.

## Running

The app fetches when the last run is an hour or more old. A background tick every 15 minutes checks that, and so does every launch and every wake from sleep, so a Mac that slept through an hour catches up when it wakes; relaunching within the hour of the last run does not fetch again. A damaged `settings.json` is due on the same schedule, so the run reports it as a setup failure (`shouldFetch()`, `ShellTests.testShouldFetch`); a missing one or one not yet verified is not. Only one run happens at a time. The menu-bar icon shows the status line and offers **Pobierz teraz** (a manual fetch, regardless of the hour), **Podsumowanie…** (the summary window, see Podsumowanie), **Ustawienia…**, **Otwórz folder faktur** and **Zakończ**.

The menu shows what the widget shows (`MenuModel.make()`, `MenuModelTests`), top to bottom:

1. The status line (`menuStatus()`, `ShellTests.testMenuStatus`).
2. The health lines below, one per current issue.
3. The year summary line, as in the widget (an orange line gets the warning symbol).
4. The newest saved invoices, up to 8, each titled `<sprzedawca> · NIP <nip> — <kwota> — <DD.MM>` (`menuInvoiceTitle()`, `MenuModelTests.testRowTitles`, `testAllEightRows`). The seller is cut to 40 characters and wrapped in a Unicode isolate, so a hostile name cannot reorder the amount, the date or the NIP (`MenuModelTests.testHostileSellerCannotReorderOrBreakTheTitle`); the NIP part is left out when the seller is already shown as `NIP …`. A name with nothing visible in it (only bidi marks, zero-width or combining characters) is shown as `NIP …` here, in the widget and in the snapshot, and the amount is passed through the same text rules and cut to 30 characters (`MenuModelTests.testAnInvisibleSellerFallsBackToTheNIP`, `testAHostileAmountIsDisplaySafe`). The failure reason in the status line and in the widget banner goes through the same rules too (`StatusLineTests.testAHostileReasonIsDisplaySafe`, `HealthTests.testTheBannerShowsADisplaySafeFailureReason`). A row opens the invoice's KSeF page through the same path as a click in the widget, and is disabled when its link is not an allowed KSeF address (`MenuModelTests.testDisallowedLinkHasNoUrl`). With no invoices the menu says `Brak zapisanych faktur.` (`MenuModelTests.testSummaryAndEmptyText`).
5. **Pobierz teraz**, **Podsumowanie…** (right after it, enabled whenever the settings are readable, also before the connection check; `MenuItemsTests.testTheSummaryItemSitsRightAfterFetchNow`, `testTheSummaryItemFollowsReadySettings`), **Ustawienia…**, **Otwórz folder faktur**.
6. `Wersja 1.0 (<build>)` (disabled) and **Zakończ**.

One health model (`health()` in `widget/Shared/Health.swift`, `HealthTests.testOrderAndTextsWithAllFacts`) decides the issues, in this order: unreadable snapshot (`Nie można odczytać danych widżetu: …`), stale data (`Dane nieaktualne — ostatnia aktualizacja DD.MM HH:mm`, three hours or more), run stuck (`Pobieranie trwa od HH:mm — jeśli widać okno Pęku kluczy, potwierdź je.`, the gate held for more than 15 minutes; `HealthTests.testRunStuck`), failed run (`Błąd pobierania: …`), expired credential, partial run (`Pobrano częściowo — reszta przy następnym uruchomieniu.`), credential expiring, a sales download problem (`Nie pobrano faktur sprzedaży: <powód>`, a warning that only the menu shows, because the snapshot does not carry it; `HealthTests.testSalesProblemIsAWarning`), notifications off (`Powiadomienia są wyłączone — włącz je w Ustawieniach systemowych`), notification alert style `none` (`Powiadomienia KSeF nie pojawiają się na ekranie — …`), and the login item off or waiting for approval (`KSeF nie uruchomi się po zalogowaniu — …`, `Zatwierdź KSeF w Ustawieniach systemowych › …`). The menu lists all of them except the failed and partial lines while the status line already states the run's outcome (`MenuModelTests.testIssuesFollowTheHealthModel`). The widget shows only the first one that it can know of from the snapshot (`HealthTests.testWidgetUsesTheSnapshotOnly`). The menu's credential lines open **Ustawienia…**.

The icon is the warning triangle when any issue is an error (a warning does not count: `iconWarns()`, `HealthTests.testIconWarnsOnErrorsOnly`); a run stuck or an expired credential therefore turns it on its own. The shell re-checks the icon every 60 seconds and on every menu open, so it changes without a run or an event (`AppDelegate.startIconTimer()`; the timer is shell code that the tests only compile, so the owner checks it).

Notification rules: nothing for a quiet complete run, one per run for new invoices (`KSeF: 2 nowe faktury`), partial or failed; a failed run with the same failure as the previous failed run on the same Europe/Warsaw day (a KSeF API error counts by its HTTP status alone, any other error by its message) does not notify again, so a lasting failure notifies once a day, not every hour. The notification and the report section for new invoices are written as soon as the download ends, before the year summary is updated, so they never wait for it. A problem that stops a run before it starts (damaged settings, unreadable credential files, missing Keychain item) is reported the same way and also writes a failed snapshot (`reportSetupFailure()`). That snapshot keeps the previous snapshot's invoices, year summary and saved-today count (for the same Europe/Warsaw day), so the widget and the menu keep their rows under the failure banner; the credential notice is recomputed from the stored certificate, so a certificate that expired or was replaced meanwhile shows its current state.

Scheduled and wake runs never read the Keychain, so a rebuilt ad-hoc app cannot leave a hidden prompt waiting for nobody. The key password is read into memory at launch (while the owner is at the Mac, so the prompt that follows a rebuild appears then; the launch run that follows is unattended and never asks a second time) and by **Pobierz teraz**, **Zapisz** and **Sprawdź połączenie**, which may ask the owner; when it is not in memory, an unattended run fails as a setup failure with `Pęk kluczy wymaga potwierdzenia — wybierz „Pobierz teraz” w menu KSeF.`, which is notified once a day like any lasting failure (`keyPasswordForRun()`, `isAttended()`, `ShellTests.testUnattendedRunsNeverReadTheKeychain`; launch, schedule and wake are unattended). After a **Zapisz** that included credentials the Keychain stays the source of truth: a saved password is cached as typed, and after a failed save the cache is refilled from the Keychain (a prompt is possible, the owner is at the window), staying empty when that read fails (`refreshPasswordCache()`, `ShellTests.testAFailedSaveRefillsTheCacheFromTheKeychain`, `testAFailedSaveWithAFailingKeychainLeavesTheCacheEmpty`, `testASuccessfulSaveCachesTheTypedPasswordWithoutReading`). A password read that started before a credential change is dropped, not cached (`PasswordCache`, `ShellTests.testAReadStartedBeforeAForgetIsNotCached`). Invoices that an earlier interrupted run saved are announced by the next run that reaches the invoice folder, attended or not.

A wrong key or key password does not hide invoices that were saved but not announced: `run()` reads them before it loads the credentials, announces them (`… Zapisano wcześniej: N.`) and then fails with the credential error (`RunTests.testUnannouncedInvoicesAreAnnouncedWhenTheKeyPasswordIsWrong`).

Every invoice saved to the index is announced at least once. A run announces the index entries that an earlier run saved but did not announce, together with its own new invoices, and then records the number of announced entries in `announced.json` in the app folder, so an app that quits, crashes or is reinstalled in the middle of a run announces what was saved at the next run (`run()`, `RunTests.testInvoicesSavedButNotAnnouncedAreAnnouncedByTheNextRun`). The first run after installing this version announces nothing old: a missing mark, a mark for another invoice folder or one beyond the index is a baseline, logged as `announce mark reset to <n>` and written at once, before the download (`run()`, `RunTests.testAFirstRunWithoutAMarkAnnouncesNothingOld`, `RunTests.testAMarkForAnotherFolderOrBeyondTheIndexIsABaseline`, `RunTests.testTheBaselineMarkIsWrittenBeforeTheDownloadSoACrashStillAnnouncesWhatWasSaved`). The mark advances only when the report or the notification was written, so a run that could write neither tries again next time (`run()`, `RunTests.testTheMarkStaysWhenNothingCouldBeAnnounced`). After a crash at an unlucky moment, between the announcement and the mark, both the notification and the report section can repeat; an invoice is never left unannounced (`run()`, `RunTests.testInvoicesSavedButNotAnnouncedAreAnnouncedByTheNextRun`). The mark counts the raw lines of `index.jsonl`, so a duplicate line cannot hide a new invoice, and a torn last line after the mark announces nothing and keeps the mark (`RunTests.testAMarkCountsRawLinesSoADuplicateDoesNotHideANewInvoice`, `testADuplicateAndANewLineAfterTheMarkAnnounceOnlyTheNewOne`, `testATornTailAfterTheMarkAnnouncesNothingAndKeepsTheMark`).

A quit during a run waits at most 8 seconds. The download stops at the next invoice (`syncInvoices()`, `SyncTests.testAStopRequestEndsTheDownloadAtTheNextInvoice`) and the year summary update before its next query (`updateLedger()`, `RunTests.testAQuitStopsTheLedgerBeforeItsNextQuery`); what was saved is announced as a partial run (`run()`, `RunTests.testAQuitDuringARunAnnouncesWhatWasSaved`), and a run stopped before it saved anything stays silent and does not rewrite the widget snapshot (`run()`, `RunTests.testAQuitBeforeAnythingWasSavedStaysQuiet`). The 8-second wait itself is in the app shell (`applicationShouldTerminate`), which the tests only compile; the owner checks it (see After updating to the safety release).

A run does its steps in this order: the purchase download, the announcement (notification and report), the year summary update, the widget snapshot and, last, the sales XML. The snapshot is therefore written before the sales step, which can take minutes, and the app is told to reload the widget at that moment, not when the run ends (`run()`, `RunTests.testTheSnapshotIsWrittenBeforeTheSalesStepAndASalesFailureLeavesItAlone`, `testTheWidgetIsToldOnceAndBeforeTheFirstSalesDownload`). The reload after the run stays; the callback only makes the widget earlier (`AppModel.perform()`, shell code that the tests only compile).

Sales invoice XML (`syncSalesXml()`): every sales invoice in the ledger gets its XML stored as `sales/YYYY/MM/<ksefNumber>.xml`, oldest storage date first, each checked against the invoice hash KSeF reported (`SalesSyncTests.testDownloadsMissingSalesOldestFirst`). It needs no metadata query of its own: the candidates come from the ledger. It runs only after a complete purchase download (`RunTests.testSalesComeAfterThePurchaseAnnouncementAndOnlyAfterACompleteDownload`) and it is never announced: no notification, no report line, no widget or menu row, and it never changes the run's status (`RunTests.testSalesAreNeverAnnounced`, `testASalesDownloadProblemReachesTheSummaryButNeverTheRunOutcome`). A rate-limited sales download, a quit, a token about to expire or the ceiling below stop the step quietly, and the next run continues (`SalesSyncTests.testARateLimitStopsTheStepQuietlyAndTheNextCallContinues`, `testAQuitStopsTheSalesStep`, `testAnAccessTokenCloseToExpiryStopsQuietly`). A hash mismatch, or a 4xx answer other than 401 and 429, skips that one invoice for the run and the step goes on with the next; after 3 such failures in a run it stops, and any other error (401, 5xx, no connection) stops it at once. The first problem of the run is shown as `Nie pobrano faktur sprzedaży: <powód>` in the summary window, never only in the log, and every skipped invoice is tried again next run (`SalesSyncTests.testAHashMismatchIsSkippedAndTheFirstOneIsReported`, `testTheStepStopsAfterThreeFailuresInOneRun`, `testAnApiRejectionOtherThanAuthenticationOrRateLimitIsSkipped`, `testAServerErrorOrAnExpiredTokenStopsTheStepAtOnce`, `testADownloadErrorStopsAndIsReported`, `SummaryTests.testNotices`). The problem is kept only in memory (`AppState.salesProblem`): after the app is relaunched the notice is gone until a later run reports it again. A ledger line whose KSeF number or issue date does not look like one is skipped and logged, because both become a path (`SalesSyncTests.testALedgerLineWithAnUnsafeNumberOrDateIsSkipped`). A first backfill of a year of sales invoices therefore takes a few hourly runs.

KSeF allows 64 single-invoice downloads per hour, so the app never saves more than 60 invoices in any rolling hour, purchases and sales together, counting earlier runs too (from `savedAt` in `index.jsonl` and `sales-index.jsonl`; `RunTests.testTheHourlyCapCountsSales`). The sales step starts a download only while fewer than 30 were saved in the last hour (`salesDownloadCeiling`, `SalesSyncTests.testTheCeilingCountsBothIndexes`), so purchases always keep at least 30 downloads an hour and always go first. When `sales-index.jsonl` cannot be read, the sales downloads of the last hour are unknown, so the purchase step stops at 30 instead of 60 for that run and both sides together cannot exceed 60 (`RunTests.testAnUnreadableSalesIndexLeavesPurchasesHalfTheHourlyCap`); a `savedAt` in the future is not counted, so it cannot block downloads (`StoreTests.testSavedSinceIgnoresSavesTimestampedInTheFuture`, `RunTests.testSalesIndexLinesFromTheFutureDoNotBlockDownloads`). A large backfill that ends with a message ending in `pobrań na godzinę.` simply continues at the next hourly run.

KSeF also allows 20 metadata queries per hour. An idle hourly run uses 3 of them (one for the purchase download, one for each side of the year summary; `RunTests.testTheLedgerCostsOneQueryPerSubjectWhenIdle`), and each **Pobierz teraz** 3. The first run after updating to the summary window is the upgrade run (see After updating to the summary window; the same rebuild runs again whenever the ledger files exist and the identity is format 1, is missing, or is format 2 but `ledger-state.json` has no `since`, which is what going back and forth between versions leaves behind, see Going back to the previous version): it renames the old ledger files to `ledger-v1.jsonl` and `ledger-state-v1.json`, writes `"since"` (the previous year) into a new `ledger-state.json` before any query, marks the folder as format 2 and rebuilds the ledger from 1 January of the previous year. That takes one download query plus the year windows of both sides: 17 until 21 December 2026 (`RunTests.testTheUpgradeRenamesAndRebuildsFromThePreviousYear`), 19 from 22 December and 11 on 1 January 2027 (`RunTests.testTheRebuildOnNewYearsDayStartsAtThePreviousYear`; every later run is idle again, `testAFolderWithLedgerFilesAndNoIdentityIsRebuiltOnce`, `testAVersionTwoFolderWhoseLedgerStateLostSinceIsRebuiltOnce`). Until both sides have completed once, the year line reads `… · podsumowanie w przygotowaniu`. A rate-limited upgrade resumes the previous year for both sides in the next runs, and so does one that was interrupted after the rename (`RunTests.testARateLimitedRebuildResumesThePreviousYearForBothSubjects`, `testAnInterruptedUpgradeStillRebuildsFromThePreviousYear`); a failed login, a dry run and **Sprawdź połączenie** never start it (`RunTests.testNoUpgradeAfterAFailedLoginOrInADryRun`). A new folder starts at format 2 without a rebuild (`RunTests.testANewFolderStartsAtVersionTwoWithoutRebuild`). The year summary pauses 500 ms before each of its queries, so that KSeF's limit of 8 queries per second is never approached. The download always runs first, and a summary that stops never changes the run's status, notification or report. But the summary shares KSeF's budget of 20 queries per hour, at 3 per run instead of 1: many **Pobierz teraz** presses within an hour can use it up, and the next download is then partial (with KSeF's rate-limit reason; it resumes at the next hourly run). Reaching the limit during the summary update stops only that update, which continues at the next hourly run.

Logs go to the unified log; run lines look like `run finished trigger=… status=… saved=…`:

```sh
/usr/bin/log show --last 1h --predicate 'subsystem == "local.ksef-daily-fetch.app"'
```

(Use the full path: in zsh, `log` alone is a shell builtin.)

## Desktop widget

A medium or large widget on the desktop lists the newest saved invoices (seller, gross amount, issue date) under `KSeF · zaktualizowano HH:mm`, with `N nowe dziś` for the invoices saved today, and the year summary as a line at the bottom. It reads only `~/Library/Application Support/ksef-daily-fetch/widget.json`, which the app rewrites after a run (except one stopped by a quit during the download, see "Where things live"); it never talks to KSeF, has no network access and can read nothing else. One banner can appear above the list. It is the first issue of the same health model as the menu's (see Running), limited to what the snapshot can show:

- `Brak danych`: no snapshot yet (nothing has been fetched since the widget was set up).
- `Nie można odczytać danych widżetu`: the snapshot cannot be read or decoded.
- `Dane nieaktualne — ostatnia aktualizacja`: the snapshot is three hours old or older, for example the Mac was off or the app is not running.
- `Błąd pobierania`: the last run failed.
- `Pobrano częściowo`: the last run was partial.
- `Certyfikat KSeF wygasa … — wybierz nowy w Ustawieniach.` (orange) or `Certyfikat KSeF wygasł … — wybierz nowy w Ustawieniach.`: the snapshot carries a credential notice (see Credential expiry); an unreadable snapshot, stale data, a failed run or a partial run takes precedence.

The year summary line is one of four, in the widget's secondary colour (orange when it is a warning):

- `2026 netto · wydatki 1230,00 PLN · przychody 0,00 PLN`: both sides are up to date as of the last run. Amounts of 10 000 and more are grouped with a non-breaking space.
- `2026 netto (stan na 26.11 11:00) · wydatki … · przychody …`: orange; the last run did not complete the refresh (a limit, a failure, or a partial download), so the totals are as of the time shown, in Warsaw time, and the next complete run clears it.
- `2026 · podsumowanie w przygotowaniu`: orange; the ledger has not yet completed once, for example right after the update, so no total is shown.
- `2026 · podsumowanie niedostępne: …`: orange; a ledger file cannot be read, with the reason (see Troubleshooting).

The first two lines can end with ` · pominięte: N` (orange): N invoices of the year, purchase or sales, were left out of the totals because KSeF's metadata for them is incomplete or invalid, for example a missing net amount. The invoices themselves are downloaded and reported as usual; only the summary skips them. The skipped invoices are listed under `skipped` in `ledger-state.json`, and the app logs each one once, when it first skips it:

```sh
/usr/bin/log show --last 1d --predicate 'subsystem == "local.ksef-daily-fetch.app" AND eventMessage CONTAINS "ledger"'
```

The lines look like `ledger Subject1 skipped "<KSeF number>": …` (`Subject2` is a purchase invoice, `Subject1` a sales invoice).

With the summary the medium widget shows two invoice rows instead of three (one under a banner); the large widget keeps eight. After a setup failure (no settings, unreadable credential files, missing Keychain item) the rows and the summary line of the previous snapshot stay, under the failure banner, and the credential notice is recomputed from the certificate (`reportSetupFailure()`, `RunTests.testASetupFailureKeepsThePreviousRowsAndSummary`, `testASetupFailureMarksACertificateThatExpiredSinceThePreviousSnapshot`); with no readable previous snapshot there are none.

The widget is part of `KSeF.app`, so installing the app installs it. Right-click the desktop, choose **Edit Widgets…**, search for "KSeF" and add the medium or large size (menu names may differ slightly). After every run the app asks the widget to refresh; otherwise macOS refreshes it about every 30 minutes. Clicking an invoice opens its KSeF page in the browser through the app, which keeps running.

Troubleshooting:

- Check sandbox access from a terminal: build the `SnapshotProbe` scheme the same way as the app (`-scheme SnapshotProbe`) and run `widget/build/Build/Products/Release/SnapshotProbe`. It prints `OK status=…` (or `MISSING` before the first run).
- Widget not in the gallery: make sure the app is in `~/Applications`, launch it once, and look for `purging` in `/usr/bin/log show --last 10m --predicate 'process == "chronod"' | grep ksef-daily-fetch`. If macOS refuses an ad-hoc widget, build with a Developer ID identity (`scripts/build-app.sh --install "<identity>"`).
- Clicks do nothing: `/usr/bin/log show --last 5m --predicate 'subsystem == "local.ksef-daily-fetch.app"'` should show `opened host=…`.

Update after a code change: `scripts/build-app.sh --install` again.

## Podsumowanie

**Podsumowanie…** in the menu opens the window `Podsumowanie KSeF`; ⌘W closes it (`MenuItemsTests.testTheMainMenuHasEditAndWindowMenusWithCmdW`). It has a minimum width of 720 points that the tests only compile (`WindowPresenter`); the owner checks it. It reads the two ledger files and the exclusion list, never writes to the invoice folder and never talks to KSeF (`loadSummary()`, `SummaryTests.testTheLoaderNeverWritesToTheFolder`, `testAnotherIdentityIsRefused`). It loads off the main thread, once per finished run or edit, and not while a run is in progress, when it says `Trwa pobieranie — podsumowanie odświeży się po jego zakończeniu.` (`SummaryLoadingTests.testTheSummaryLoadsOnceForAKeyAndAgainWhenAnythingItDependsOnChanges`, `testNothingLoadsWhileARunIsInProgress`, `testTheStatusTextNamesAnInProgressRunOrTheLoad`). From the top:

- **Notices** (`SummaryTests.testNotices`): `Stan na DD.MM HH:mm` (the last complete refresh); `Podsumowanie w przygotowaniu — pierwsze pobranie z KSeF jeszcze się nie zakończyło.` and `Podsumowanie niedostępne: <powód>` (a damaged ledger line, an unreadable file or a folder of another identity), which show nothing else; and in orange `Pominięte faktury z nieprawidłowymi metadanymi: N (nie są wliczone).`, `Pominięte powtórzone wpisy w pliku ledger.jsonl: N.` and `Nie pobrano faktur sprzedaży: <powód>`. Every file name, number and reason passes through `displayText()` and is shown with `Text(verbatim:)`, so an invoice number or a seller name cannot add formatting or links (`SummaryTests.testHostileNamesAreDisplaySafe`, `testInvoiceNumbersAreDisplaySafeAndShort`, `SummaryRenderTests.testRenderHostile`).
- **Szacunek podatków**: a card for the current VAT period (`Grudzień 2026 (okres trwa)`, `IV kwartał 2026 (okres trwa)`) and one for the previous period (`SummaryTests.testMonthlyCards`, `testQuarterlyCards`). Each has a VAT line, `VAT należny A − VAT naliczony B = do zapłaty A−B` or `= nadwyżka naliczonego B−A`, and a ryczałt line, `Ryczałt 12%: przychód netto P × 12% = T` (`testASurplusAndAHalfRate`). VAT counts every currency, because KSeF reports `vatAmount` in PLN; the ryczałt base is the net of sales invoices in PLN only, T is never negative and is rounded half away from zero to the grosz (`testRyczaltRoundsHalfAwayFromZeroInWholeGrosze`). Notes appear when they apply: `Pominięte w ryczałcie: N faktury w innych walutach (…)` (`testForeignNoteJoinsCurrencies`), `W tym okresie są faktury zaliczkowe lub rozliczeniowe (N) — kwoty mogą być policzone podwójnie.` (`testAdvanceNote`) and the owner's exclusions (below). A period the ledger does not reach says `Brak danych za ten okres: podsumowanie obejmuje faktury od 1 stycznia <rok>.` (`testPreviousPeriodBeforeCoverage`, `testAPreviousQuarterBeforeCoverageIsNamedAsSuch`). While the summary is pending or unavailable there are no estimates (`testNoEstimatesWhilePendingOrUnavailable`). Invoice types `Zal`, `Roz`, `KorZal` and `KorRoz` are flagged; how KSeF reports PEF, FA_RR and `Upr` invoices is not confirmed. Under the cards the window always shows this disclaimer, which `ExclusionsTests.testTheDisclaimerIsPinned` pins:

  > To szacunek, nie rozliczenie podatkowe. Liczony tylko z faktur w KSeF, według miesiąca wystawienia faktury — VAT i przychód mogą należeć do innego miesiąca (np. gdy fakturę wystawiasz po wykonaniu usługi), a VAT naliczony można odliczyć także później. Nie uwzględnia sprzedaży zaewidencjonowanej tylko na kasie fiskalnej, zakupów spoza KSeF (np. z zagranicy), ograniczeń w odliczaniu VAT (np. 50% przy samochodach), składek ZUS i zdrowotnej ani innych odliczeń. VAT obejmuje faktury w walutach obcych (KSeF podaje VAT w złotych); ryczałt liczony jest tylko z faktur w złotych. Ryczałt liczony za ten sam okres co VAT i według jednej stawki — przy kilku stawkach to przybliżenie. Sprawdź kwoty w swojej ewidencji lub u księgowej.

- **Years and the month table** (`SummaryTests.testYearsAndCoverage`, `testMonthTable`): a picker for the current year and, when the ledger starts in the previous one, the previous year. Rows `Styczeń` … `Grudzień` up to the current month, then `Razem`, with the columns `Wydatki netto`, `Przychody netto`, `VAT naliczony`, `VAT należny` and `Różnica` (output minus input); net cells show PLN and, beneath it, one `+ <kwota> <kod>` line per other currency, never converted (`testMonthsStopAtTheCurrentMonth`, `testAFutureDatedInvoiceExtendsTheTableSoTheTotalStaysTheSumOfTheRows`). Months are by issue date in Warsaw time, as in KSeF's own records, so the table can be compared with them.
- **`Najwięksi dostawcy` and `Najwięksi klienci`**: the top 5 by PLN net, then one more row, `Pozostali dostawcy` or `Pozostali klienci`, holding every other invoice of the year (summed like a party, without an identifier, newest first); no party is dropped for a zero total, so a stranger's invoice with a net of 0 and some VAT is in the list too and every purchase can be excluded. Parties are grouped by identifier type and value, never by name, and ties end with the identifier, so the order is stable; the label is the last non-empty name, then `NIP …`, `VAT UE …` or `Identyfikator …`, and the identifier stands beside it (`· NIP 5260250991`), except when the name fell back to the identifier, which is shown once (`SummaryTests.testTopListsGroupByIdentifier`, `testTopListsEndWithARemainderRowHoldingEveryOtherInvoice`, `testTheRemainderRowIsAbsentWhenNothingRemainsAndNamesClientsApart`, `testAPurchaseWithNoNetAmountIsStillReachableForExclusion`, `testPartiesWithTheSameNameAndTotalKeepAStableOrder`, `testANameWithNothingVisibleFallsBackToTheIdentifier`). Buyers without an identifier form `Nabywcy bez identyfikatora`, lines without counterparty data `Kontrahent nieznany`. A row expands into its invoices of the year, newest first (`DD.MM.RRRR · numer`, with the type when it is not a plain `Vat`, and the net amount in its own column on the right, which no invoice number can fake or push out of view: `testANumberCannotFakeTheAmount`), and an invoice opens its KSeF page in the browser through the same allow-list as the widget's links, only when its date and its hash (43 Base64 characters and `=`) have the expected shape (`testPartyRowsListTheirInvoicesWithLinks`, `testOnlyCheckedValuesMakeALink`, `KsefLinkTests`). A currency code is shown as is only when it is three capitals, otherwise cut down like any text (`testACurrencyIsShownAsIsOnlyWhenItIsThreeCapitals`). A sum too large for the arithmetic is treated as a damaged ledger, with the notice `Podsumowanie niedostępne: Uszkodzony plik ledger.jsonl`, never a crash (`testAnOverflowingLedgerSumMakesTheSummaryUnavailableInsteadOfCrashing`). That is also how a sales invoice opens for now: the stored XML is not shown.
- What KSeF TEST returned for the buyer (`SummaryProbeE2ETests`): a Polish buyer is `Nip` with the NIP; an EU buyer is `VatUe` with the country prefix in the value (`DE123456789`); a buyer without an identifier is `None` with an empty value.

Excluding purchase invoices from the estimates: anyone can issue an invoice to the owner's NIP, so each purchase invoice in an expanded supplier row has the checkbox `Pomiń w szacunku`, and an excluded invoice is struck through. The list is `estimate-exclusions.json` in the private app folder, outside the invoice folder, so a ledger rebuild keeps it; a missing file excludes nothing and an unreadable one is counted as empty, with the orange notice `Nie można odczytać listy pominiętych faktur — szacunek liczy wszystkie.`, and the next toggle rewrites it; when the file cannot be written, the window shows the red notice `Nie udało się zapisać zmiany „Pomiń w szacunku”: <powód>` above the content until the next successful toggle or the reload after a run (`SummaryLoadingTests.testAFailedExclusionWriteGivesAnErrorNotice`, `AppStateTests.testAFailedExclusionWriteIsKeptUntilASuccessfulToggle`, `SummaryRenderTests.testRenderExclusionWriteError`) (`ExclusionsTests.testWritesAndReadsTheListPrivately`, `testAMissingFileMeansNothingIsExcluded`, `testAnUnreadableFileIsReportedAndRewrittenAtTheNextToggle`, `SummaryTests.testAnUnreadableExclusionListCountsEverything`, `testExclusionsSurviveARebuild`). Only purchases with a well-formed KSeF number can be excluded (`ExclusionsTests.testABadNumberThrowsAndWritesNothing`, `SummaryLoadingTests.testOnlyAPurchaseRowCanBeExcluded`). An exclusion changes only the VAT estimate's input VAT, which then carries the note `Pominięte przez Ciebie: <n> <faktura|faktury|faktur> zakupu — VAT naliczony <V> nie jest wliczony.`; the month table keeps its full `VAT naliczony` with a `*` and the line `* zawiera faktury pominięte w szacunku.`, and nothing else changes: not the files, the notifications, the report, the year line, the ryczałt or the top lists (`SummaryTests.testExclusionsChangeOnlyTheEstimate`, `testExclusionsNeverTouchSalesOrTheRyczalt`).

## Credential expiry

A KSeF certificate has an end date, and an app with an expired one stops fetching. The app reads the date from the saved `.crt` (`Certificate.notAfter`, `CertificateTests.testNotAfterOfTheFrozenCertificates`), never from the key or the password, and counts calendar days in Warsaw time (`credentialValidity()`, `CredentialValidityTests.testDaysLeftCountsWarsawCalendarDays`).

- **Settings window:** `Ważny do DD.MM.RRRR HH:mm` (Warsaw time); from 30 days before, orange with `— wygasa za N dni` (`dziś`, `jutro`) and the renewal advice; after the date, red `Wygasł … — pobieranie nie działa.` (`credentialSettingsLine()`, `CredentialValidityTests.testSettingsLines`, `SettingsRenderTests.testRenderCredentialWarning`, `testRenderCredentialExpired`).
- **Menu and icon:** from 30 days before, a line `Certyfikat KSeF wygasa za N dni (DD.MM.RRRR HH:mm)`, after the date `Certyfikat KSeF wygasł …` (an error, so the icon changes); the line opens **Ustawienia…** (`credentialMenuLine()`, `CredentialValidityTests.testMenuLines`, `HealthTests.testCredentialExpiredIsAnError`).
- **Widget:** the same state as a banner, through the snapshot's `credentialNotice`, written by every run from 30 days before the date, including after it (`credentialSnapshotNotice()`, `RunTests.testACredentialCloseToExpiryPutsTheNoticeInTheSnapshot`, `testAFreshCredentialWritesNoNotice`). After the date the snapshot also carries `"credentialExpired": true` and the widget shows the notice as an error banner, ordered after a failure and before a partial run (`HealthTests.testWidgetShowsAnExpiredCertificateAsAnError`, `RunTests.testAnExpiredCredentialThatKsefStillAcceptsMarksTheSnapshotExpired`).
- **Notification:** `KSeF: certyfikat wkrótce wygaśnie` once at each threshold: 30, 7 and 1 days before, at most one per check, the smallest threshold that has been reached (`remindCredentialExpiry()`, `CredentialValidityTests.testRemindsOncePerThreshold`, `testAFirstLookAtFiveDaysSendsOneReminder`). It is checked after every run and every setup failure, never in a connection check. The record is `credential-reminder.json` in the app folder, written only after the notification was shown, so a posted reminder is not repeated after a restart and a failed one is retried at the next run (`testAFailedNotificationIsRetriedAtTheNextRun`); another certificate starts over (`testANewCertificateStartsOver`), an unreadable record counts as empty (`testAnUnreadableStateCountsAsEmpty`).
- **After the date:** a login that KSeF rejects after the end date fails with `Certyfikat KSeF wygasł DD.MM.RRRR HH:mm. Wygeneruj nowy w Aplikacji Podatnika KSeF i wybierz go w Ustawieniach.` instead of KSeF's own code; the original error is logged as `login failed with an expired certificate: …`. A login that KSeF still accepts after the date continues (`RunTests.testALoginRejectedAfterExpiryNamesTheExpiredCertificate`, `testAnExpiredCertificateKsefStillAcceptsKeepsFetching`, `testADryRunNamesAnExpiredCertificate`).

Renewal: in Aplikacja Podatnika KSeF request a new **Authentication** certificate, then in the app open **Ustawienia…**, choose the new `.crt` and `.key`, type the new password, press **Zapisz**, then **Sprawdź połączenie**.

## Leftovers of the old setup

Only the owner runs these; nothing in the app needs them.

```sh
# in the main checkout of this repository
rm config.json
rm -rf node_modules
ls data   # delete data/ only if it holds nothing you want
# the old credential copies: first make sure the original .crt and .key are kept somewhere safe
rm -r ~/.config/ksef-daily-fetch
security delete-generic-password -s ksef-daily-fetch
rm -f ~/Library/Logs/ksef-daily-fetch.log
ls ~/Library/LaunchAgents | grep ksef   # expected: nothing (no LaunchAgent was installed)
```

## After updating to the year summary

The year summary and the removal of the TypeScript fetcher are installed by building again after merging: `scripts/build-app.sh --install`. Only the owner can verify these; the build was checked offline and on the KSeF TEST environment (see Development), never against production, in the real widget host or with real invoices.

1. The footer appears in the real medium and large widget after the first run, in light and dark appearance; the medium widget shows two rows.
2. The first run after the update completes the ledger (the line has no `stan na`); `ledger.jsonl` and `ledger-state.json` appear in the invoice folder, and the files that were there before are untouched. That run reads the year from 1 January, so it uses up to 11 metadata queries.
3. Expenses and incomes match the owner's own records for the year (net, by issue date), including any correction, advance or settlement invoice and foreign-currency invoice.
4. After a run that hits a limit or fails, the line shows `(stan na …)` in orange and clears at the next complete run.
5. On 1 January the line switches to the new year at the first run.
6. Delete the leftovers of the old setup that are no longer needed (Leftovers of the old setup, above).

## After updating to the safety release (before 31 December)

Install by building again after merging: `scripts/build-app.sh --install`. Only the owner can verify these; the tests run offline against a fake KSeF and temporary folders, never against production or the real app.

1. The first run after installing announces nothing old, and the unified log has `announce mark reset to <n>`. The app otherwise behaves as before.
2. Quitting during **Pobierz teraz** (menu, **Zakończ**) quits within about 8 seconds. Invoices saved before the quit are announced then, or by the next run.
3. On 1 January the first run adds the invoices stored late on 31 December to `ledger.jsonl` (issue date up to 2026-12-31, stored after the last run of 2026).
4. After the ad-hoc install the first launch asks once for Keychain access to the key password; allow it. The widget still loads.

## After updating to the menu and credential reminder

Install by building again after merging: `scripts/build-app.sh --install`. Only the owner can verify these; the tests run offline against a fake KSeF, fake notifications and temporary folders, never against production or the real app.

1. The menu shows the summary line, the health lines and up to 8 invoices with their NIPs; clicking an invoice opens its KSeF page.
2. The settings window shows `Ważny do <date>`, and the 30-day notification arrives once when it is due; compare the date with the one in Aplikacja Podatnika KSeF.
3. The widget still reads its 0600 snapshot: the invoices appear after the next run, or `SnapshotProbe` prints `OK` (build it as described under Desktop widget). Whether the sandboxed widget may read a 0600 file was not confirmed offline.
4. After a rebuild, a scheduled run does not raise a Keychain prompt: it either runs, or fails with `Pęk kluczy wymaga potwierdzenia — wybierz „Pobierz teraz” w menu KSeF.`; **Pobierz teraz** then asks once.
5. `Wersja 1.0 (<build>)` matches the commit that was installed, and `~/Applications/KSeF-previous.zip` exists after the install.

## After updating to the summary window

Install by building again after merging: `scripts/build-app.sh --install`. Only the owner can verify these; the tests run offline against a fake KSeF and temporary folders, and the E2E tests against KSeF TEST with random NIPs, never against production or the real app.

1. The first run renames `ledger.jsonl` and `ledger-state.json` to `ledger-v1.jsonl` and `ledger-state-v1.json` and rebuilds the previous and the current year (up to 19 metadata queries; 17 until 21 December). The year line reads `… · podsumowanie w przygotowaniu` until it is done, then returns. If the first run stops on KSeF's limit, the next ones continue; the unified log has `ledger moved aside as ledger-v1; rebuilding from <previous year>`.
2. The month table matches the owner's own records (net, by issue date), and the top lists name their real suppliers and clients with the right identifiers. Buyers without a NIP appear as `Nabywcy bez identyfikatora` or by their EU VAT number.
3. With their VAT period and rate set (see Set up), the estimates are plausible for a closed period. This needs the answers to the questions below.
4. Sales XML appears under `sales/` within a few hourly runs (at most 30 downloads an hour with purchases counted, so a year of sales takes a few runs), with no notification and no report line for it. Purchase notifications are never late. A client's invoice in the window opens its KSeF page.
5. Excluding a purchase invoice (`Pomiń w szacunku`) changes only the estimate card, which shows its note, and the exclusion is still there after a later run.
6. Only the owner's Mac shows these, because the tests only compile them: the summary window cannot be made narrower than 720 points and the month table is not clipped; the widget reloads as soon as a run has written its snapshot, before the sales step ends; ⌘W closes the summary window.

Questions only the owner can answer, because they decide what the estimates mean:

1. Is VAT settled monthly or quarterly, and ryczałt monthly or quarterly? The estimates use the one VAT period for both; if the two differ, ryczałt needs its own setting.
2. Which ryczałt rate applies? With several rates the estimate uses the one entered and is approximate.
3. Are invoices issued after the month of the service? The estimates go by the month of the issue date.
4. Are there sales in a foreign currency? They count in VAT but are left out of the ryczałt estimate, with a note.

## Known limits

- The invoice folder is trusted against other local software: a symlink inside it (for example `invoices/` or `sales/`) is followed, so another program that can write to the folder can redirect where invoices are stored or read from. The app does not defend against that.
- `since` in `ledger-state.json` is not checked. Editing it by hand to an earlier year makes the next runs rebuild from 1 January of that year, which costs metadata queries (about 4 per side for each extra year, against 20 per hour), and a later year hides the earlier ones.

## Troubleshooting

- `podsumowanie niedostępne: Uszkodzony plik ledger.jsonl, linia N`: that line of `ledger.jsonl` is damaged somewhere other than the end (a torn last line is handled below). Quit the app, delete both `ledger.jsonl` and `ledger-state.json` in the invoice folder, and start the app: the ledger is read again, but only from 1 January of the current year (`since` is then the current year), so the previous year is hidden in the window and a period before it says `Brak danych za ten okres: …`; the `ledger-v1*` backups are not read. Deleting only the damaged line would not help, because the checkpoint has already passed it and the invoice would never come back. `Uszkodzony plik ledger-state.json` is handled the same way (`LedgerTests.testABadMiddleLineStillStops`, `testStartsAtWarsawNewYearWithoutACheckpoint`, `testAnExplicitRebuildYearSetsTheFloor`).
- A last line of `ledger.jsonl` or `index.jsonl` that was cut off mid-write (no newline, not valid JSON) is dropped by the run, which logs `dropped a torn last line of <file>` and adds `Usunięto uszkodzoną ostatnią linię pliku <file>.` to the day's report; the invoice it described is fetched again. The summary window only skips such a line and never repairs the file (`LedgerTests.testATornLastLineIsDroppedAndCut`, `testTheReadOnlyLoaderNeverWrites`, `StoreTests.testTheIndexToleratesATornLastLineAndDuplicates`, `RunTests.testATornIndexLineIsNotedInTheReport`, `testATornLedgerLineIsNotedInTheReportToo`). A duplicated line (the same side and KSeF number twice) is counted once and shown as `Pominięte powtórzone wpisy w pliku ledger.jsonl: N.` (`LedgerTests.testDuplicatesAreCountedOnce`).
- `Folder faktur zapisała nowsza wersja aplikacji (format N) — zaktualizuj aplikację.`: the invoice folder was written by a newer version of the app than the one running. Install the newer one; nothing was read or changed (`FolderIdentityTests.testANewerFolderIsRefused`). Going back to the previous app version is described under Going back to the previous version: it keeps working on the folder, and the next complete run of the new version rebuilds the ledger.
- A corrupt line in `index.jsonl` fails the run loudly (`Uszkodzony plik index.jsonl, linia N`). The XML stays on disk; delete or fix that line and the next run downloads the invoice again.
- `Pęk kluczy wymaga potwierdzenia — wybierz „Pobierz teraz” w menu KSeF.`: an unattended run could not use the key password because the app does not hold it in memory (the Keychain request at launch was declined or left unanswered, or the one after a failed **Zapisz** was). Choose **Pobierz teraz** in the menu and allow the Keychain access; scheduled runs work from then on.
- `Certyfikat KSeF wygasł …`: the certificate's end date has passed. Renew it (Credential expiry).
- `Token dostępu wkrótce wygaśnie.`: the run ended early because the access token was about to expire; the next run continues.
- A failed run appends a `BŁĄD` section to the day's report and notifies, except when it repeats the previous failed run's reason on the same Europe/Warsaw day.
- `Uszkodzony plik ustawień`: `settings.json` was edited by hand or damaged; open **Ustawienia…**, correct the fields and press **Zapisz**.
- A "Passwords…" popup appears under a settings field and blocks typing: press Esc and click the field again.

## Development

```sh
xcodegen generate --spec widget/project.yml --project widget

# offline tests of the Swift library (KsefCore)
xcodebuild -project widget/KsefWidget.xcodeproj -scheme KsefCoreTests -destination 'platform=macOS,arch=arm64' -derivedDataPath widget/build test
# widget tests; add TEST_RUNNER_WIDGET_RENDER_DIR=<dir> to also write PNG renders
xcodebuild -project widget/KsefWidget.xcodeproj -scheme KsefWidgetTests -destination 'platform=macOS,arch=arm64' -derivedDataPath widget/build test
# settings window tests, with PNG renders of its states
mkdir -p widget/build/renders && TEST_RUNNER_SETTINGS_RENDER_DIR="$PWD/widget/build/renders" xcodebuild -project widget/KsefWidget.xcodeproj -scheme KsefAppTests -destination 'platform=macOS,arch=arm64' -derivedDataPath widget/build test

# against KSeF TEST only (network; not 16:00-18:00 Warsaw time, the TEST maintenance window)
xcodebuild -project widget/KsefWidget.xcodeproj -scheme KsefE2ETests -destination 'platform=macOS,arch=arm64' -derivedDataPath widget/build test -only-testing:KsefE2ETests/AuthE2ETests
xcodebuild -project widget/KsefWidget.xcodeproj -scheme KsefE2ETests -destination 'platform=macOS,arch=arm64' -derivedDataPath widget/build test -only-testing:KsefE2ETests/FetchE2ETests
xcodebuild -project widget/KsefWidget.xcodeproj -scheme KsefE2ETests -destination 'platform=macOS,arch=arm64' -derivedDataPath widget/build test -only-testing:KsefE2ETests/SummaryProbeE2ETests
```

Every pull request (when opened and on each update) is built and tested by `.github/workflows/ci.yml` on a hosted macOS runner: it selects the newest non-beta Xcode 27, generates the project, runs `KsefCoreTests`, `KsefWidgetTests` and `KsefAppTests` with both render folders set (the PNGs are uploaded as the `renders` artifact), fails when any test was skipped except the opt-in Keychain test, compiles `KsefE2ETests` without running them, and runs `scripts/build-app.sh`. It does not run the KSeF TEST E2E tests and installs nothing.

`FetchE2ETests` (both sides of one invoice, income and expense, the counterparty keys of both ledger lines, `formatVersion` 2 and the seller's sales XML with its hash) takes 4–8 minutes, and `SummaryProbeE2ETests` (a correcting and a EUR invoice, an EU buyer and a buyer without an identifier, printing the metadata KSeF returns for them) about 6; TEST allows 20 metadata queries per hour, so run each at most twice an hour, and not from 27 to 31 December, when the year ledger needs one more window per side.

The fixtures in `widget/CoreTests/Fixtures/` are frozen outputs of the removed TypeScript implementation (see their README); the RSA signature must stay byte-identical to `xades-rsa.json`.

What was verified, and where:

- On the KSeF TEST environment: the XAdES login with an RSA and an EC self-signed certificate, a full send, fetch and second run through the real `run()`, the counterparty fields of both sides, the buyer shapes (`Nip`, `VatUe` with the country prefix, `None` with an empty value) and the sales XML stored with a matching hash (`KsefE2ETests`).
- Offline: all `KsefCoreTests` (ports of the 142 TypeScript tests plus the settings, schedule and status line), `KsefWidgetTests` and `KsefAppTests`; the RSA XAdES output is byte-identical to the TypeScript signer's.
- Not verified at all until the owner does it (first-run checklist): production login, the Keychain adapter and its prompt, the Documents prompt, notifications, the login item, the scheduler over a day, and the widget in the real widget host.

Building or testing registers the built app with LaunchServices; unregister it afterwards (`scripts/build-app.sh` does this for its own build):

```sh
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PWD/widget/build/Build/Products/Release/KSeF.app"
```

See `AGENTS.md` for the project rules.
