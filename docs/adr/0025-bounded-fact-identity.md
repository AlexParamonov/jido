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

Jido bounds fact identity itself. A value whose canonical document fits 8_192 items
is hashed as its own value, as before. A larger map keeps its keys, because Runic
projects a component's value, effects and control ports from the fact value, and each
field over the bound becomes one bounded content reference holding the whole value; a
value that is not a map becomes one reference as a whole. Jido resolves the reference
before an Action, a Join, or a resumed Turn reads the value. Only this item bound
changes anything: Runic's byte and depth limits, and a value with no portable
identity at all, still fail with their original cause, and a Session request still
refuses a document that has no portable identity.

## Consequences

Turn length no longer decides whether a Turn runs, and 12 bounded facts stay inside
Runic's document limit, which is the arithmetic behind the bound. A value inside the
bound keeps the identity digest recorded before this change, so stored history stays
comparable and nothing needs rewriting. A value over the bound costs one identity hash
of the original plus the serialization that carries it: on the fork's ReAct memory
benchmark, with turn documents of about 10.7k canonical items, Turns took 10-18%
longer and peak memory rose 5-29% over the unbounded rule that failed the same runs.

## References

- [`Jido.Exec.Fact`](../../lib/jido/exec/fact.ex), [`Jido.Session`](../../lib/jido/session.ex)
- [Execution obligations](../../test/contracts/jido/execution.obligations.md) (`jido.execution.I26`)
- [Conversation obligations](../../test/contracts/jido/conversation.obligations.md) (`jido.conversation.I3`)
