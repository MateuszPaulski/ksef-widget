# ADR-0021 — The checkpoint records the index's entry count, and a shrunk index is recovered and announced as one summary line

Date: 2026-12-17
Status: accepted

## Context

`state.json` holds the checkpoint from which the next run lists invoices. `index.jsonl` is the set of saved invoices and the dedupe set (ADR-0014 counts its raw lines for the announce mark).

**How the index can lose lines while `state.json` stays as it is:**
- a restore from an older copy;
- a merge or sync conflict;
- an accidental edit.

**What then goes wrong:**
- The checkpoint stays ahead, so the lost invoices are never downloaded again. That is a silent gap.
- A plain rewind is not enough either. Each later run would re-download up to 60 invoices, and the existing notifications would list these old invoices as new, every hour, until the gap closed.

**What the announce mark does:**
- It never announces an old invoice by itself, because a shrink only lowers line positions.
- An invoice that was saved but not yet announced when the shrink happened can drop below the mark.

Design: `docs/superpowers/specs/2026-12-17-ksef-invoice-viewer-design.md` (7.9).

## Decision

1. **Recorded count.** `state.json` gains the optional `indexEntries`: the number of distinct index entries after dedupe and torn-line truncation, written with every checkpoint. Duplicates and a torn tail therefore never count as a loss.
2. **Rewind.** A run (never a dry run or a read-only loader) that finds fewer entries than `indexEntries` rewinds the checkpoint at once and persists it.
   - The new checkpoint is the earlier of the stored checkpoint and the newest surviving `permanentStorageDate`, or the start date when nothing survives.
   - It also persists the optional `recoverUntil`, the old checkpoint. Every checkpoint write keeps `recoverUntil` until the checkpoint passes it.
3. **Recovered invoices.** A saved invoice whose `permanentStorageDate` is at or before `recoverUntil` is recovered, not new. It is never listed in the new-invoice report list or notification.
4. **Notification.** A run that detected the loss, or recovered any invoice, sends one notification titled `KSeF: uzupełnianie pliku index.jsonl`, with a one-line body:
   - the loss (detection run only);
   - `Ponownie pobrane: <k>.`;
   - the count of new invoices;
   - the partial-run reason;
   - `Szczegóły w raporcie.`

   This notification takes the place of the partial and complete variants. Failed runs keep the existing failure notification. Report notes record the loss and the recovered count. A run never sends more than one notification.
5. **Schema rules (ADR-0015).** Both keys are optional, and a missing `indexEntries` disables the check. The existing `state.json` goldens still load, and the writer test changes additively.

## Consequences

- **What the owner sees.** A lost tail is downloaded again and announced as recovered, one summary line per run, and never as a list of old invoices posing as new.
- **Middle losses are not recovered.** Invoices lost from the middle are older than the newest survivor, so the rewind does not reach them. The owner is told, and the documented full re-download (delete `state.json` and `index.jsonl` together) recovers everything.
- **Unannounced invoices at the moment of a loss** may not be announced one by one. The loss itself is announced.
- **Rollback.** An older build ignores and drops both keys. The check is then off until the next checkpoint written by a newer build, and a recovery in progress is then announced as new invoices (at least once, which is safe).
- **Cost.** A recovery costs metadata queries and downloads within the existing caps.

## Amendment (2026-12-17, from the reviews of PR C1)

- **Recovered after a crash.** Invoices re-downloaded by a run that died before announcing them are still recovered in the next run (entries after the announce mark with a storage date at or before `recoverUntil`), so the "never as a list of old invoices" consequence also holds across a crash. Only a recovery that was already open when the run started counts for this: in the run that detects a loss, invoices saved earlier and not yet announced are still announced as new. The price that remains: if that detecting run ends without announcing them before its checkpoint passes `recoverUntil` (it dies, or it fails or stops early and can write neither the report nor the notification), the next run counts them as recovered.
- **Quit.** A run that detected the loss always sends the recovery notification, also when a quit stops it before any download.
- **Damaged keys.** A wrong-typed `indexEntries` or `recoverUntil` is treated as missing, and a `recoverUntil` in the future is dropped, so a hand-edited `state.json` cannot fail every run or hide new invoices for good.
- **Middle losses.** The report note itself now says that invoices removed from the middle do not come back and how to download everything again.
- **Not covered.** The widget's count of today's new invoices and its newest rows include re-downloaded invoices on the day of a recovery. The 60-per-hour download cap is computed from the index, so it forgets downloads whose lines were lost.
