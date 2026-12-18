# Architecture decision records

Hard-to-reverse decisions for this project. One record per file in `docs/adr/`; this file is only the index. Records are never rewritten: a changed decision gets a new record that supersedes the old one.

| ADR | Date | Status | Decision |
|---|---|---|---|
| [ADR-0001](docs/adr/0001-typescript-node22-local-launchd.md) | 2026-11-26 | superseded by ADR-0008 | TypeScript on Node 22, run daily by a local LaunchAgent |
| [ADR-0002](docs/adr/0002-ksef-certificate-xades-auth.md) | 2026-11-26 | accepted | Authenticate with a KSeF certificate and a XAdES signature, not a KSeF token |
| [ADR-0003](docs/adr/0003-hwm-metadata-sync-file-state.md) | 2026-11-26 | accepted | Incremental sync by PermanentStorage HWM via the metadata query, with file-based state |
| [ADR-0004](docs/adr/0004-hand-written-client-xml-crypto.md) | 2026-11-26 | superseded by ADR-0009 | Hand-written KSeF client; `xml-crypto` for the XAdES signature |
| [ADR-0005](docs/adr/0005-native-widgetkit-app-in-swift.md) | 2026-11-26 | accepted; host app superseded by ADR-0011 | Native WidgetKit desktop widget in a small Swift app, ad-hoc signed, next to the TypeScript fetcher |
| [ADR-0006](docs/adr/0006-widget-snapshot-file-with-sandbox-read-exception.md) | 2026-11-26 | accepted | The fetcher shares data with the widget through a JSON snapshot in Application Support, read via a sandbox read-only exception |
| [ADR-0007](docs/adr/0007-hourly-fetch-schedule.md) | 2026-11-26 | superseded by ADR-0010 | Fetch every hour instead of once a day |
| [ADR-0008](docs/adr/0008-native-swift-menu-bar-app.md) | 2026-11-26 | accepted | One native Swift menu-bar app replaces Node, launchd and the terminal setup |
| [ADR-0009](docs/adr/0009-swift-client-system-crypto.md) | 2026-11-26 | accepted | Hand-written KSeF client in Swift with system crypto and a canonical-by-construction XAdES signer |
| [ADR-0010](docs/adr/0010-in-app-hourly-scheduler.md) | 2026-11-26 | accepted | In-app hourly scheduler, login item and native notifications instead of launchd and osascript |
| [ADR-0011](docs/adr/0011-unsandboxed-host-app-and-secret-storage.md) | 2026-11-26 | accepted | Unsandboxed host app; credentials in its own folder, key password in the login Keychain |
| [ADR-0012](docs/adr/0012-ad-hoc-signing-optional-developer-id.md) | 2026-11-26 | accepted | Ad-hoc signing by default; the owner may re-sign with their Developer ID through the build script |
| [ADR-0013](docs/adr/0013-sales-metadata-and-year-ledger.md) | 2026-11-27 | accepted; start rule superseded by ADR-0016 | The app also syncs sales-invoice metadata into a year ledger in the invoice folder |
| [ADR-0014](docs/adr/0014-announce-every-saved-invoice.md) | 2026-12-15 | accepted | Every saved invoice is announced at least once |
| [ADR-0015](docs/adr/0015-schema-evolution-and-read-goldens.md) | 2026-12-15 | accepted | Persisted formats evolve additively; inherited data fixtures are read-compatibility goldens |
| [ADR-0016](docs/adr/0016-ledger-across-the-year-boundary.md) | 2026-12-15 | accepted | The year ledger resumes across the year boundary and accepts an explicit rebuild start (supersedes ADR-0013's start rule) |
| [ADR-0017](docs/adr/0017-credential-validity.md) | 2026-12-15 | accepted | Credential validity: reminders keyed by certificate fingerprint, sanitised snapshot text, the cause named after a failed login |
| [ADR-0018](docs/adr/0018-ledger-v2-and-format-version.md) | 2026-12-15 | accepted | Ledger v2 lines, a folder format version, a rebuild from the previous year, dedupe on read and a tolerated torn last line (amends ADR-0013) |
| [ADR-0019](docs/adr/0019-sales-invoice-xml.md) | 2026-12-15 | accepted | The XML of sales invoices is stored too, never announced, within a ceiling of the shared download cap (supersedes part of ADR-0013) |
| [ADR-0020](docs/adr/0020-invoice-viewer.md) | 2026-12-17 | accepted | Invoices are shown by a native viewer built from the stored XML, and exported as PDF from the same views |
| [ADR-0021](docs/adr/0021-checkpoint-index-entries.md) | 2026-12-17 | accepted | The checkpoint records the index's entry count, and a shrunk index is recovered and announced as one summary line |
| [ADR-0022](docs/adr/0022-invoice-count-setting-and-local-row-rewrite.md) | 2026-12-18 | accepted | The number of latest invoices is a setting carried by the snapshot's row count; Zapisz rewrites only the rows (amends ADR-0006) |
