# `PlannerPromptBuilder` performance

See [`planner.md`](../planner.md) for prompt format and privacy. These are the optimizations that keep assembly fast (December 2026).

- Each element is serialized once. Budget searches add precomputed sizes, and the final text is assembled once. In debug builds, an `assert` checks the accounting.
- Fields are normalized individually with an ASCII fast path and a cache. Escaping traverses entities only when `&` is present.
- Count UTF-8 bytes, not characters: `\r\n` is one two-byte `Character`.
- Caches are keyed by scalars or bytes: `String` and `Character` use canonical equivalence and would substitute decomposed `é` for the composed form.
- A field beginning with a combining mark, ZWJ, variation selector, or emoji modifier is normalized together with the other fields; otherwise secure-field detection changes.

Measured with a synthetic 500-element snapshot on a development Mac (20/12/2026): 18.9 ms in release before the escaping and normalization changes, and 9.1 ms after all fixes. Debug went from 31 ms to 24 ms.

The growth test compares 500 and 2,000 elements and requires a ratio below 8× (see [`testes-sensiveis-a-tempo.md`](testes-sensiveis-a-tempo.md)).
