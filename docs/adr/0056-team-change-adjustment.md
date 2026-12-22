# 0056. Adjust projections for a team change

- **Status:** Accepted
- **Date:** 2026-12-22
- **Issue:** #56

## Context

[ADR 0051](0051-bench-and-goalie-valuation.md) found that, in the hockey backtest, players who changed NHL team since the prior season land below their blended projection and players who stayed land above it. The blend ignores the move. This ADR reads that finding against held-out seasons and proposes what to test next. It changes no code.

## Findings

Over the 10 league-seasons (two leagues, 2022-2026), the top 300 players by projection each season (2854 player-seasons; 508 changed team), points scored minus blended projection:

| Season | Gap, movers minus stayers (points) | Movers |
|---|---|---|
| 2022 | -25.9 | 47 |
| 2023 | -28.0 | 170 |
| 2024 | -28.9 | 121 |
| 2025 | -32.5 | 89 |
| 2026 | -9.8 | 81 |

- **The gap is consistent in direction and about 28 points in the first four seasons**, 10 in the last, which is smaller but the same sign. By position in the held-out seasons (2025-26): forwards -25, goalies -27, defensemen +2 (25 movers), so it is a forward and goalie effect and the defense sample is too small to say.
- **It is not a large share of the error.** A typical player's error against projection is about 41 points held out (mean absolute). Subtracting the fitted mover gap (-31, fitted on 2022-24) lowers the held-out 2025-26 mean absolute error from 41.0 to 40.2 (2%), and raises the in-sample 2022-24 error from 55.3 to 56.2. Half the gap does a little better held out (40.3). The earlier backtest reading holds: it explains about 1 of 12 late-round points a pick.
- **Not tested yet:** line placement, power-play role and team trends, which need a new field from `sports_ingest` (a consumer request there), and the effect on the backtest pick total.

## Decision requested

Test a team-change discount as an option, not a default, and keep it only if it raises the backtest pick total:

1. **A mover discount.** Add an optional discount for a player whose latest-season team differs from his projected team (ESPN's `pro_team_id` per season), forwards and goalies only, set at half the fitted gap (about -15 points) because the full gap barely helps held out and the last season's was a third of it. Off by default.
2. **The backtest decides.** Run it on the same 10 league-seasons as ADR 0051, with the weights fitted on 2022-24 and checked on 2025-26, and report the real-room and same-room pick totals. Keep it only if both periods improve (the bar used for the drafting shape and the goalie weights); otherwise leave it as an unmerged option, as the maintainer asked.
3. **Line placement and team trends** stay a later step: they need new data, so open a `sports_ingest` consumer request only if item 2 shows the move matters in the backtest.

## Results

The maintainer approved testing the discount (2026-12-22). Built as `ValueBoard.new(mover_discount:)`, off by default, and run on the same 76 team-seasons (45 in 2022-24, 31 in 2025-26), our board's pick total per team-season:

| Discount | Real room | 2022-24 change | 2025-26 change | Same room | 2022-24 change | 2025-26 change |
|---|---|---|---|---|---|---|
| Before (none) | 4768.0 | | | 4670.2 | | |
| Half-size (-15) | 4764.0 | -31.8 | +36.3 | 4677.9 | +5.2 | +11.5 |
| Full-size (-30) | 4793.6 | -9.8 | +76.8 | 4673.2 | +7.8 | -3.9 |

**Not kept as a default.** The bar was a higher pick total in both periods. In the real room both sizes lose on 2022-24 and win on 2025-26, so the sign flips; in the same room the half-size improves both periods but by 0.2%. It is a wash at this sample size, as the 2% error improvement suggested. The option stays in the code, off, for combining (PR 70).

## Alternatives considered

- **Skip it.** The effect on the error is 2% and the late-round gap is mostly explained already (ADR 0051). Cheapest, but leaves a systematic, consistent bias on about 17% of the pool.
- **Fit the discount per player from line and power-play data.** The right model, but it needs data we do not have and cannot be checked before the simple version shows any value.

## Consequences

If item 2 passes, the board gets one more option beside the shrink in ADR 0045; if not, nothing changes. No licensed data is involved: team changes come from ESPN's player pool.
