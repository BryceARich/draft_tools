# 0101. Past the starters, the football board takes only RB, WR and TE depth

- **Status:** Proposed
- **Date:** 2026-12-23
- **Issue:** #101

## Context

The football backtest ([ADR 0025](0025-football-review-and-backtest.md)) trails the real picks on the
best lineup ([ADR 0051](0051-bench-and-goalie-valuation.md)). A read-only investigation (one league,
2022-25, 46 team-runs; aggregates only, `football-board-gap/findings.md`) found where. By round 9 the
board's lineup slots are full, and its fallback, the best value left, takes another QB or K: 3.8 bench QBs
and 0.7 bench Ks a team, against 0.6 and 0.0 in the real drafts. Real drafters spend rounds 10-16 on RB
and WR who replace busts, which the best lineup rewards (starter points from rounds 9-16: 474 real, 258
ours).

Replayed with the rule "past the starters, never take a QB, K or D/ST", the best lineup rose by 42 points
a team (1616 to 1658, SE 11) and the pick total fell from 2509 to about 2190, since bench QBs no longer
count.

## Decision

We will add a drafting shape, `Backtest::SHAPES` `:skill_depth` (the mechanism of ADR 0051 items 3 and 4).
It rules a player out while no open starting slot can take him, unless he plays RB, WR or TE
(`Backtest::SKILL_DEPTH`). An open flex slot counts as a slot he can take: with a superflex `OP` slot open,
a QB is still fine. If the rule rules out everyone left, the pick falls back to the unshaped choice.

The football backtest (`ReviewSource#backtest`, and the demo's) turns it on for `:ours`. Hockey is
unchanged.

No football calibration is added here. The same investigation found per-position shrinkage (QB and TE
slopes near 0.5) worth a further 20 to 40 points, but from one league: ADR 0045 is the template when more
leagues are in.

## Alternatives considered

- **Cap bench QBs and kickers with a position limit.** The league's own limits are for roster rules, and
  ESPN's football limits allow several QBs. A shape rule keeps the league's limits true.
- **Re-rank the bench by a replacement level for depth.** More principled, but a bigger change to the
  value board, and the simple rule already captures the +42.
- **Count a TE once as depth.** The investigation floated it; TE is already in `SKILL_DEPTH`, so it is
  covered without a special case.

## Consequences

- The football backtest's pick total falls by design (bench QBs stop counting); read the best lineup.
- Evidence is one league (suggestive, SE 11); re-check when a second league's history is readable.
- IDP positions (DL, LB, DB) are also ruled out past their starters. No known league of the maintainer's
  drafts IDP; if one does, add its positions to `SKILL_DEPTH`.
- The live board's columns still list every position; this rule shapes the replayed strategy only.
