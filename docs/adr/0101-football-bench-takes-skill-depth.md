# 0101. In the football backtest, past the starters, take only RB, WR and TE depth

- **Status:** Proposed
- **Date:** 2026-12-23
- **Issue:** #101

## Context

The football backtest ([ADR 0025](0025-football-review-and-backtest.md)) trails the real picks on the
best lineup, the football measure ([ADR 0051](0051-bench-and-goalie-valuation.md) item 5). A read-only
investigation (aggregates only; its notes are in the project's shared files, not this repo, and its scripts
need a URL-keyed cache this repo doesn't have, so nothing here reproduces the numbers) found where. By round
9 the board's lineup slots are full, and its fallback, the best value left, takes another QB or K: 3.8 bench
QBs and 0.7 bench Ks a team, against 0.6 and 0.0 in the real drafts. Real drafters spend rounds 10-16 on RB
and WR who replace busts, which the best lineup rewards (starter points from rounds 9-16: 474 real, 258 ours).

**Sample and room.** One of the maintainer's two football leagues (the other's settings weren't in the
cache), 2022-25, 46 team-seasons, in the **real room** (one team replayed at a time, the rest as drafted),
with ADR 0051's position limits and "same kind" displaced picks. That is ADR 0025's "after, same kind
added" row, scoped to one league: our board's best lineup is 1616 here (1616 there on 58 team-seasons; the
1650 in the other rows is before "same kind"), against 1762 for the real picks (1757 on 58). The real-room
pick total is 2509 against 2481 for the real picks.

**Result.** Replayed with "past the starters, never take a QB, K or D/ST", the best lineup rose 42 points a
team (1616 to 1658; the real picks 1762), and the pick total fell from 2509 to about 2190, since bench QBs no
longer count. The standard error of 11 treats the 46 team-runs as independent; they come from a few drafts
(four seasons of one league), so it is probably too small. Treat the effect as suggestive.

**Not the app's settings.** The 1616 baseline is ADR 0025's "same kind" row; the app's backtest runs with
`same_kind` off (ADR 0025's 1650 row). So +42 was measured with a setting the page doesn't use.

**Not measured.** The same room (every team using our board) and per-period (2022-24 against 2025-26)
results that ADR 0051 item 7 asks for. Until they're run, this ADR stays Proposed. They are filed as a proposed ticket, [C2-63]; the rule is on by
default for football in the meantime (the maintainer can turn it off with `GAME_SHAPES`).

## Decision

We will add a drafting shape, `Backtest::SHAPES` `:skill_depth` (the mechanism of ADR 0051 items 3 and 4).
It rules a player out while no open starting slot can take him, unless he plays RB, WR or TE
(`Backtest::SKILL_DEPTH`). An open flex slot counts as a slot he can take: with a superflex `OP` slot open,
a QB is still fine. If the rule rules out everyone left, the pick falls back to the unshaped choice.
`Backtest::GAME_SHAPES` holds each game's shapes (football `[:skill_depth]`, hockey none) and
`ReviewSource#backtest` and the demo read it.

It shapes only the `:ours` strategy. A team whose real pick was taken by another team's replay still falls
back to our board's best player left for a slot it needs, without the rule.

The football backtest page now judges the "beats N of M teams" count on the best lineup, and says why its
league points fall.

No football calibration is added here. The same investigation found per-position shrinkage (QB and TE
slopes near 0.5) worth a further 20 to 40 points, but from one league: ADR 0045 is the template when more
leagues are in.

## Alternatives considered

- **Tier-aware ranking, `ranking: :tiers` ([ADR 0026](0026-tier-and-run-aware-pick-suggestions.md)).** The
  closest alternative, and it targets the same lineup measure. On 58 team-seasons it raised the best lineup
  70 points in the real room (+96 on 2022-24, +34 on 2025-26) and lowered it 32 in the same room, with the pick
  total down 9%. This rule is +42 in the real room on a different sample (46 team-runs of one league), so the
  two are not directly comparable, and the combination hasn't been run. Tiers stays opt-in; this rule is
  simpler (no lookahead) but is untested in the same room.
- **Cap bench QBs and kickers with a position limit.** The league's own limits are roster rules, and ESPN's
  football limits allow several QBs. A shape rule keeps the league's limits true.
- **Re-rank the bench by a replacement level for depth.** More principled, but a bigger change to the value
  board.

## Consequences

- The football backtest's pick total falls by design (bench QBs stop counting); read the best lineup.
- The rule allows any number of TEs and any RB/WR/TE depth; "a TE once" from the investigation is not
  enforced.
- IDP positions (DL, LB, DB) are also ruled out past their starters. No known league of the maintainer's
  drafts IDP; if one does, add its positions to `SKILL_DEPTH`.
- D/ST season points are scored without ESPN's slot overrides until C2-53 lands. The investigation assumed
  this lowers both sides' lineups about equally (about 85 points) and didn't test it; it changes the totals
  above either way.
- The live board's columns still list every position; this rule shapes the replayed strategy only.
- Evidence is one league's 46 team-runs; ADR 0025's 58 team-seasons span two leagues, but the investigation
  could read only one's settings. Re-run it on both with the app's settings, plus the same-room and
  per-period checks ([C2-63]).
