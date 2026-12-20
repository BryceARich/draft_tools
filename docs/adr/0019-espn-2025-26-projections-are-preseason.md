# 0019. Use ESPN's 2025-26 projections as the backtest's preseason input

- **Status:** Accepted
- **Date:** 2026-12-20
- **Issue:** #19

## Context

The 2025-26 hockey backtest (C2-12) must use only what was known before October 2025. Its value
board (C2-14) blends ESPN's projection with past seasons ([ADR 0004](0004-projection-blend.md)).
ESPN serves one projected season total per player and season: the `statSourceId` 1 row that
`PlayerPool#projected_stats(seasons: [2025])` reads (`sports_ingest` ADR 0035). The row carries no
date, so it could be the preseason projection or one ESPN kept updating during the season. If it was
updated, it leaks hindsight into the backtest.

## Finding

The 2025-26 projection row is ESPN's **preseason** projection, frozen around the start of the
season. Checked on 2026-12-20 against ESPN's **public** player pool
(`fhl/seasons/2026/players?view=kona_player_info`, no cookies; 1,738 players, 371 with a
projection row). No private league data was used. GP is stat 30, points stat 16.

**Players hurt early in the season keep full-season projections.** If ESPN had updated the row in
season, these would look like the shortened seasons they became:

| Player | Projected GP / P | Actual GP / P |
|---|---|---|
| Patrik Laine | 57 / 49 | 5 / 1 |
| Chris Tanev | 71 / 19 | 11 / 2 |
| William Karlsson | 72 / 47 | 14 / 7 |
| Alexander Romanov | 74 / 23 | 15 / 1 |
| Kyle Palmieri | 82 / 52 | 25 / 18 |
| Pierre-Luc Dubois | 81 / 62 | 29 / 19 |
| Tyson Foerster | 80 / 50 | 29 / 17 |
| Victor Hedman | 77 / 69 | 33 / 17 |

**News from before the season is in it.** Players whose absence was known before opening night
(7 October 2025) are projected short:

| Player | Projected GP | Known before the season |
|---|---|---|
| Alex Pietrangelo | 0 | Ruled out for 2025-26 before camp |
| Aleksander Barkov | 8 | Hurt in camp 25 September, surgery, out 7 to 9 months |
| Matthew Tkachuk | 46 | Summer surgery, out "until December" (18 September) |

**The rates follow the year before, not the year itself.** For 304 skaters with 40+ projected and
actual games in both seasons, projected points per game correlates 0.93 with 2024-25 (mean gap 0.08)
and 0.84 with 2025-26 (mean gap 0.13). Macklin Celebrini was projected 79 points and scored 115;
Connor McDavid 128 and scored 138.

**Side finding: ESPN's public 2025-26 ADP is gone.** In the same pool every player's
`ownership.averageDraftPosition` is 230.0, so last season's ADP can't be read back from ESPN's
public data.

To repeat the check: fetch the pool for seasons 2025 and 2026 with
`X-Fantasy-Filter: {"players":{"limit":5000}}` (without a filter ESPN returns 50 players), take the
season-total rows (`statSplitTypeId` 0, `scoringPeriodId` 0), and compare stat 30 and 16 between
`statSourceId` 1 and 0.

## Decision

- **Projections are in.** C2-14 (as-of board) uses ESPN's 2025-26 projection row as its preseason
  projection input, through `ProjectionBlend` as it is.
- Players without a projection row (most of the pool) fall back to history alone, as ADR 0004
  already does.
- **The comparison bar is the league's own draft order**, not ESPN ADP, since the public 2025-26 ADP
  is gone. C2-12 states its bar against draft order; ESPN ADP is used only for seasons where a
  snapshot saved it (`sports_ingest` M7-01).

## Alternatives considered

- **Leave projections out; use ADP and draft order.** The fallback the plan named in case the row
  was updated in season. The evidence says it wasn't, and the public ADP it would lean on is gone.
- **Leave projections out; use history only.** Throws away a real preseason signal, and rookies
  would have nothing.
- **Down-weight the projection for possible leakage.** No leakage was found to correct for.

## Consequences

- The backtest can run on ESPN's public data and each user's own league draft order, with nothing
  league-specific in git.
- **Accepted downside:** the row reflects news up to about opening night. A league that drafted in
  early September didn't know about Barkov's camp injury; the board did. This flatters the board a
  little for those few players. C2-12 can flag players whose projected GP is under 60 so the user
  sees them.
- ESPN could rewrite past rows later, and nothing in the payload says when a row last changed.
  Dated snapshots (`sports_ingest` M7-01, kept outside the repo) make the 2026-27 backtest
  independent of that.
- C2-12's criteria should say "against the league's draft order" rather than "against ESPN ADP" for
  2025-26.
