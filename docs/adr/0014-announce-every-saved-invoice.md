# ADR-0014 — Every saved invoice is announced at least once

Date: 2026-12-15
Status: accepted

## Context

A run saves each new invoice (its XML, then its `index.jsonl` line) and announces them only after the whole download: one report section and one notification. If the app quits, crashes or is reinstalled between a save and that point, the invoice is in the index. The next run then treats it as known and never announces it, while the owner relies on the notification to learn the legal receipt date.

The app does not handle a quit request, and the install script waits 10 seconds for the app to quit. The architecture review ranked this first. New control state goes into the private app folder, not into the widget-readable snapshot (review K1). Design: `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md` (6.1, 7.2).

## Decision

- **The mark.** A new file in the app folder, `announced.json` (`{"dataDir":"<absolute invoice folder path>","indexLines":<n>}`, 0600), records how many index entries have been announced for that invoice folder.
- **Each run** announces the entries beyond the mark together with the run's new invoices, then writes the mark.
- **A baseline.** A missing or unreadable mark, a mark for another folder, or a mark larger than the index is a baseline: nothing older is announced. A run that finds no usable mark writes the baseline mark at once, before the download, so invoices saved by a run that dies lie beyond it and are announced next time.
- **A quit request during a run.**
  - The download stops at the next invoice boundary, and the ledger before its next query.
  - The run announces what it saved: a partial outcome with the pinned reason, or nothing when there is nothing to announce. A run stopped by a quit during the download does not rewrite the snapshot, so the relaunch is due as before; a quit that lands during the year-summary step of an otherwise completed run still rewrites it.
  - The mark advances only when the report or the notification succeeded.
  - The app replies to the termination request when the run ends, or after 8 seconds, whichever comes first.

## Consequences

- Announcement is at-least-once. A crash between the report and the mark write repeats an announcement; one is never lost.
- **Changing the invoice folder** resets the baseline silently: no flood of old invoices.
- **Quitting during a long rate-limit wait** quits after 8 seconds. The next run announces what was saved.
- **Formats.** `state.json`, `index.jsonl` and the snapshot are unchanged.
