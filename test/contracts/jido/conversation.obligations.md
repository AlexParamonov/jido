---
modules:
  - Jido.Session
---

## Purpose

Protect the portable, revisioned Session boundary in `value_model`. This
component owns Session revision rules, lifecycle immutability, portable
encoding and decoding, and Agent state validation. It uses the ordered history
from `jido.thread`.

## Obligations

### jido.conversation.I1 — Portable revisioned Session

- **scope:** `Jido.Session`
- **must:** Advance the Session revision consistently with changes to its
  Thread and preserve the nested history through Session encode and decode.
- **kind:** persisted-format
- **status:** active

### jido.conversation.I2 — Validate the portable Session boundary

- **scope:** `Jido.Session`
- **must:** Enforce portable Session invariants in Agent state. Read supported version 1 fields and defaults. Return a tagged error for conflicting fields and malformed nested data.
- **kind:** persisted-format
- **status:** active

### jido.conversation.I3 — Encode a Session for identity use

- **scope:** `Jido.Session.encode_for_runic/1`
- **must:** Return the portable document for a valid Session, whatever the length of its history: a document larger than one canonical identity document is hashed as a bounded content reference by `jido.execution`. Return a tagged error for an invalid Session and for document values that have no portable identity at all.
- **kind:** persisted-format
- **status:** active
