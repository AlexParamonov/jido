# ADR 0025 Bound fact identity locally instead of raising the Runic limit

- Status: Accepted
- Date: 2026-12-07

## Context

A fact carries its value's whole shape to Runic, and Runic hashes that value as the
fact's identity document. Its canonical encoder refuses a document over 100_000
items. A long ReAct Turn keeps a growing conversation in Agent state, so one Turn's
fact value passed that limit and the durable Turn failed inside scheduling with a
canonical item-count error while the same Agent ran at a shorter history. Runic's
limit belongs to its identity format, so raising it would change every identity
digest that Runic has already recorded.

## Decision

Jido bounds fact identity itself. A value whose whole canonical document fits 8_192
items is hashed as its own value, as before. A larger map keeps its keys, because Runic
projects a component's value, effects and control ports from the fact value, and each
field over the bound becomes one bounded content reference holding the whole value. Keys
are rewritten by the same rule as an in-bound value, so a key with no portable identity
becomes a reference like any other value and the keys Runic projects stay byte-identical.
A field that fits keeps its own structure, and when the bounded fields still do not fit
together every field becomes a reference, so the bound holds for the fact document as a
whole and not only per field; a value that is not a map becomes one reference as a whole.
A whole-value reference would not do: it drops the keys Runic projects, and the consumer's
input binding re-expands the referenced value into a document over the same limit. Jido
resolves the reference before an Action, a Join, or a resumed Turn reads the value. Only
this item bound changes anything: Runic's byte and depth limits, and a value with no
portable identity at all, still fail with their original cause, and a Session request still
refuses a document that has no portable identity.

## Consequences

Turn length no longer decides whether a Turn runs. A fact document is at most 8_192 items
for a fact value map of at most 1_023 top-level keys, because a fully referenced key costs
8 items, and a Runic Join of up to 12 maximum-size bounded facts stays inside Runic's
100_000-item document limit. That is the arithmetic behind the bound and the widest Join
it proves: the fork's measured production Join is 6 contributions, and a fan-in wider than
12 maximum-size facts, a fact value map past about 1,000 top-level keys, or a fact value
whose map keys are themselves voluminous is outside what this bounds rather than rejected
by it: such a fact keeps all of its data and still encodes for Runic on its own, and what
is lost is the margin the bound buys for the Join of it. A value inside the bound keeps
the identity digest recorded before this change, so stored history stays comparable and
nothing needs rewriting. A fact whose document fell between the bound and Runic's limit
encoded before this change and is a reference now, so a resumed run that re-derives such a
value records a different payload digest for the same content; records already written
still verify, and the fork needs no continuation drain. The bound buys encodability, not
smaller storage: a reference keeps the whole value, so stored volume, durable record size
and peak memory are unchanged, and the new work is one identity probe of the value, plus,
only for a value over the bound, one probe per field, one more over the bounded fields
together and one hash of each referenced value.
On the fork's ReAct memory benchmark, with turn documents of about 10.7k canonical items,
Turns took 10-18% longer and peak memory rose 5-29% over the unbounded rule that failed
the same runs.

## References

- [`Jido.Exec.Fact`](../../lib/jido/exec/fact.ex), [`Jido.Session`](../../lib/jido/session.ex)
- [Execution obligations](../../test/contracts/jido/execution.obligations.md) (`jido.execution.I26`)
- [Conversation obligations](../../test/contracts/jido/conversation.obligations.md) (`jido.conversation.I3`)
