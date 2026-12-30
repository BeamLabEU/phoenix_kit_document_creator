# PR #70 follow-up

Merged as `e4f0d93`. Findings of `CLAUDE_REVIEW.md`:

| Finding | State |
|---|---|
| A false "nothing is deleted" on a web-only node | Fixed in `208c0d4`: `cleanup_schedule/1` answers `:unknown` when the node's peer never leads, with a test. Not tried on a real multi-node host |
| The advice does not cover every host | Not changed: the warning itself is right, and a longer text would need translating again |
| Oban Pro's DynamicCron | Not changed: needs a host that moved the entry into the database by hand |

Gate on `208c0d4`: every step of `mix precommit` passes, 1197 tests, 0 failures,
1 skipped.
