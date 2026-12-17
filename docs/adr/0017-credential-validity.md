# ADR-0017 — Credential validity: reminders keyed by certificate fingerprint, sanitised snapshot text, the cause named after a failed login

Date: 2026-12-15
Status: accepted

## Context

An expired KSeF certificate stops every fetch. The app stores the owner's certificate and can read its `notAfter` without the password or the network. The owner wants notifications at 30, 7 and 1 days, each sent once and remembered across restarts, and a state they can see in the menu, the settings window and the widget.

The architecture review asked for:
- one health model rendered alike by the icon, the menu and the widget;
- "credential validity" rather than certificate expiry alone, since token authentication is under research;
- new control state only in the private app folder;
- attacker-controlled text sanitised where the snapshot is written, with the NIP beside names.

What KSeF answers for an expired certificate is not documented, and neither candidate answer says "expired". The frozen test certificates expire on 2026-12-26.

Design: `docs/superpowers/specs/2026-12-15-ksef-menu-cert-months-taxes-design.md` (6.3, 6.4, 7.4–7.8).

## Decision

**Reading validity.** Credential validity is read from the stored certificate: `notAfter` (lenient; never checked during loading) and the SHA-256 fingerprint of the DER.

**Remembering reminders.** A new app-folder file, `credential-reminder.json` (`{"fingerprint":"<hex>","threshold":<1|7|30>}`, 0600), records the last threshold notified for that certificate. It is written only after the notification was posted. A new certificate has a new fingerprint and starts over.

**The snapshot (ADR-0006).**
- It gains an optional, display-ready `credentialNotice` from 30 days before expiry.
- It gains an optional `credentialExpired`, written as `true` only once the certificate has expired, so the widget can show that as an error.
- Its invoices gain an optional `sellerNip`.
- The seller text is written stripped of control and bidi characters and capped at 200 characters.
- The snapshot folder and file become 0700/0600.

Old snapshots decode as before, and the installed widget ignores the new fields.

**No local stop.** Only a login that fails after `notAfter` gets a Polish reason naming the expired certificate. KSeF's own reason goes to the log.

## Consequences

- A parser bug or a wrong clock cannot stop a working certificate. An expired one costs one login attempt per hourly run, and no metadata query.
- The snapshot golden's writer test changes for the sanitised seller (ADR-0015 rule 5); the golden itself is unchanged.
- The medium widget loses one invoice row while the notice and the summary footer both show.
- A token mode, if adopted, adds its own `validUntil` to the same model.
- Extends ADR-0006 and ADR-0011; supersedes neither.
