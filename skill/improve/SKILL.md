---
name: improve
description: Run one round of the improvement loop on the aft repository. Use when asked to improve, extend or optimize aft itself, not when using aft to play media.
license: MIT
---

# Improve aft, one round at a time

Each round leaves a better tool and a better loop for the next round.

1. **Read** [`BACKLOG.md`](BACKLOG.md): open ideas and the lessons from earlier rounds.
2. **Pick** one to three small moves. Prefer a bug you can reproduce, then a missing capability,
   then a cheaper axis.
3. **Reproduce first.** For a bug, write the failing test before the fix. For a capability, write
   the test that describes it.
4. **Change** `bin/aft`, its help text, `README.md` and `skill/aft/SKILL.md` together.
5. **Gate** with `tests/gate.sh`. Drop any move that makes an axis worse. If one got better, run
   `tests/gate.sh --update`. Never edit `tests/axes.tsv` by hand.
6. **Prove it on a real server** with `AFT_INTEGRATION=1 tests/private-server.sh tests/integration.sh`,
   which starts a throwaway PipeWire. Do not run the test on someone's live desktop without asking.
7. **Improve the loop.** If a bug got past the gate, add the test or axis that would have caught
   it. Then update `BACKLOG.md`: remove what is done, add what you noticed, record the lesson.
8. **Open a pull request.** CI runs the same gate against the axes on `main`. Merging needs the
   owner's say-so.

## Limits

- Never skip, weaken or delete a test or an axis to pass. If an axis is wrong, say so in the pull
  request and let the owner decide.
- Keep `aft` a single Bash script with no daemon. New dependencies must be optional.
- Stop when no candidate move improves an axis, fixes a bug or adds something a user would ask for.
