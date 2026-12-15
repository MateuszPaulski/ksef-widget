# ADR-0015 — Ledger lines carry the counterparty; the ledger covers years continuously; one in-place enrichment of existing lines

Date: 2026-12-15
Status: accepted

## Context

The owner wants a month-by-month breakdown with the largest suppliers and clients, and VAT and ryczałt estimates for the current and the previous period. The year ledger (ADR-0013) has no counterparty. KSeF metadata gives the seller (`nip`, `name`) and the buyer (`identifier {type: Nip|VatUe|Other|None, value}`, `name`).

The owner's existing `ledger.jsonl` already holds the year's lines without them. The installed build sums every line it reads, deduplicating only when it writes.

ADR-0013 starts each subject at the later of its checkpoint and 1 January of the current year. In January, that loses the invoices stored between the last run of the old year and midnight, which belong to the "previous period" the estimates show.

Design: `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md` (6.4, 7.6).

## Decision

**New lines.** New ledger lines gain `counterpartyType`, `counterpartyId` and `counterpartyName`, after `vatAmount`, the last two omitted when null:
- for purchases: `Nip`, the seller's NIP and the seller's name;
- for sales: the buyer identifier's type and value and the buyer's name, all verbatim.

The presence of `counterpartyType` is the only marker of such a line. Lines without it are read and summed as before.

**`ledger-state.json`** gains three keys:
- `since`: the first year covered from its 1 January. When absent it is inferred from the earliest KSeF-number date, plus one day; with no lines, it is the current year.
- `counterpartiesAt`.
- `backfill`: a cursor per subject.

The key order is `Subject2, Subject1, completeAt, since, counterpartiesAt, backfill, skipped`.

**Continuous coverage.** The live sync starts at the subject's checkpoint, or at 1 January of `since`. An older checkpoint is no longer skipped. This supersedes ADR-0013's start rule.

**One-time backfill.** While `counterpartiesAt` is absent and some line lacks the marker, each run walks both subjects from `since` with the backfill's own cursor, after the live sync. For each window it atomically rewrites `ledger.jsonl`: the listed invoices' lines gain their counterparty, and every other line keeps its bytes. When both subjects reach the open window, `counterpartiesAt` is written and the cursor removed. A fresh ledger gets `counterpartiesAt` at its first complete sync, without a backfill. This is the one exception to ADR-0013's append-only rule; the file never holds two lines for one invoice.

## Consequences

**Cost.** The first run after the update spends up to 11 metadata queries, or 13 from 27 December and in January (20 per hour allowed). A limit pauses only the backfill, which resumes from its cursor. Idle runs stay at 3.

**Rollback.** A rollback to the installed build:
- reads the enriched file correctly (unknown keys are ignored, and there are no duplicate lines);
- rewrites `ledger-state.json` without the new keys.

A later re-upgrade then repeats the backfill, idempotently.

**After a long pause** the ledger resumes at its checkpoint, not at the current year's start. That may take several hourly runs.

**The previous year** is available to the summary window exactly when `since` is earlier than the current year.

**Fixed data.** The counterparty shapes (`VatUe` prefix, `None` value) are stored verbatim, so a different shape on PROD needs no migration.

**Relation to other records.** Supersedes ADR-0013's start rule and amends its append-only rule. Extends ADR-0003.
