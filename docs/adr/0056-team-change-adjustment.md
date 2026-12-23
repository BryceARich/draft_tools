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

**Not kept as a default.** The bar was a higher pick total in both periods. In the real room both sizes lose on 2022-24 and win on 2025-26, so the sign flips; in the same room the half-size improves both periods but by 0.2%. It is a wash at this sample size, as the 2% error improvement suggested. The option is not on `main`: it is kept in PR 70, a draft left open on purpose, off by default, for combining with other changes.

## Does the new team matter? (follow-up look, 2026-12-22)

The maintainer asked whether moves to good teams are rewarded and moves to bad teams hurt, and whether a mover can be compared with his line mates before and after. One league, 224 movers among the top 300 projected players, 2022-2026. "Gap vs stayers" is points less projection, minus the same measure for players who stayed (same season and position group). "Strength" is the new team's fantasy points from its players the season before, split into thirds within a season.

| Group | Movers | Gap vs stayers |
|---|---|---|
| All movers | 224 | -25.9 |
| Forwards, new team weak / middle / strong | 51 / 45 / 54 | -37.0 / -17.3 / -36.7 |
| Defensemen, new team weak / middle / strong | 13 / 10 / 16 | -15.7 / +5.7 / -11.6 |
| Goalies, new team weak / middle / strong | 15 / 9 / 11 | -20.8 / -47.2 / -7.5 |
| Forwards and goalies, moved to a stronger team | 85 | -34.9 |
| Forwards and goalies, moved to a weaker team | 100 | -25.0 |
| Forwards and goalies, new team improving | 117 | -30.8 |
| Forwards and goalies, new team declining | 68 | -27.5 |

- **No reward for a good team.** Movers lose ground whatever the new team's strength, and the strong-team forwards do no better than the weak-team ones. Moving to a stronger team is, if anything, a little worse (-35 against -25), in both 2022-24 (-34 against -25) and 2025-26 (-39 against -25). The groups are small and the middle third is noisy, so this is "no pattern", not a finding.
- **Line mates cannot be tested.** sports_ingest has game logs and season totals but no shift or line data, so there is no way to name a mover's primary line mates. The team's offence level above is the stand-in, and it shows nothing.
- **Verdict:** a feature keyed on the new team's strength or trend is not worth building. A line-mate feature would need a line-combination source (the free NHL shift charts, or a paid one) and is only worth that if the maintainer wants to pursue the mover gap further. The flat half-size discount (PR 70) stays an option.

## Who improves after a move? (follow-up look, 2026-12-22)

The maintainer asked whether the movers who beat expectation share anything knowable at draft time. Same 224 movers. "Improved" means a mover whose points less projection beat the average stayer's of his season and position (70 of 224, 31%).

| Measure known at draft time | Improved (70) | Fell (154) |
|---|---|---|
| Projected points | 165.9 | 169.3 |
| Points two seasons back | 65.5 | 68.3 |
| Old team strength | 1513.5 | 1513.3 |
| New team strength | 1400.5 | 1449.4 |
| New team trend | 169.8 | 203.3 |

| Group | Movers | Improved |
|---|---|---|
| Forwards | 150 | 25% |
| Defensemen | 39 | 51% |
| Goalies | 35 | 37% |

- **Nothing predictive.** No measure correlates with the gap beyond 0.04 over all seasons, and the ones that look something on one period flip on the other: projection is +0.15 on 2022-24 and -0.28 on 2025-26, and the points ratio is -0.15 and +0.27. By projection third, the top, middle and lower thirds improve 35%, 25% and 33% of the time, with no order.
- **Position is the only difference.** Defensemen improve about half the time and forwards a quarter, which is the forward and goalie penalty already in this ADR.
- **Not tested:** age and career stage, and role (top six, power play), because the ESPN player lines carry neither and sports_ingest has no line or role data. A birth-date source would be the first thing to try if the maintainer wants to continue.

## Alternatives considered

- **Skip it.** The effect on the error is 2% and the late-round gap is mostly explained already (ADR 0051). Cheapest, but leaves a systematic, consistent bias on about 17% of the pool.
- **Fit the discount per player from line and power-play data.** The right model, but it needs data we do not have and cannot be checked before the simple version shows any value.

## Consequences

If item 2 passes, the board gets one more option beside the shrink in ADR 0045; if not, nothing changes. No licensed data is involved: team changes come from ESPN's player pool.
