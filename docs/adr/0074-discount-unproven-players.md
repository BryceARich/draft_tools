# 0074. Discount players with no stats last season

- **Status:** Proposed
- **Date:** 2026-12-22
- **Issue:** #74

## Context

[ADR 0051](0051-bench-and-goalie-valuation.md) found that the board's late picks (rounds 11-22) hold a tail of players who score under 20 points: 10% of our late picks against 2% of the real picks (all teams), though the board projected them near 199 points. This ADR looks for what those players have in common that the board can know on draft day.

ESPN's injury status is not usable for this yet: `sports_ingest` reads it only from current rosters (`Rosters`), not from the player pool, and not for past seasons, so a backtest cannot see it. What the pool does carry for every past draft is last season's stat line. So the test uses that.

## Findings

Our late picks in the real room, by what the board could see last season (76 team-seasons, aggregates only):

| Last season | Our late picks | Share | Points a pick | Projected | Under 20 points | Real picks' share |
|---|---|---|---|---|---|---|
| No stats line | 66 | 7.2% | 9.9 | 193 | 94% | 1.1% (10 picks, 75.5 points) |
| Under 30 games | 12 | 1.3% | 149.3 | 198 | 42% | 4.9% |
| 30-59 games | 255 | 28.0% | 189.2 | 186 | 1% | 32.5% |
| 60+ games | 579 | 63.5% | 186.8 | 190 | 4% | 61.5% |

Players with no stats line last season (rookies, players back from another league, players who sat out) are 7% of our late picks and almost all of the busts: the blend has no history for them and falls back to ESPN's projection, which is high. The real picks rarely take them.

## Decision

We will add an `availability:` option to `ValueBoard`, off by default: `{unproven: 0.5}` multiplies the points of a player with no stats line last season by 0.5. `ReviewSource` takes it through `board_options:` for hockey and reads last season's games from the lines it already fetches. If last season can't be read, nothing is discounted.

Measured as the maintainer's rule asks: kept only because it improves both periods, in both rooms.

Hockey, 76 team-seasons, one team on our board at a time. Real room: the other teams draft as they did. Same room: every other team drafts by our board. Rounds 11-22 are the "late" rounds.

| Room | Measure | Period | Before | After (`unproven: 0.5`) |
|---|---|---|---|---|
| Real | Pick total | 2022-24 | 5224 | 5343 |
| Real | Pick total | 2025-26 | 4203 | 4407 |
| Real | Pick total | All | 4807 | 4961 |
| Real | Late points a pick | 2022-24 | 186.0 | 196.3 |
| Real | Late points a pick | 2025-26 | 157.0 | 170.5 |
| Real | Late picks under 20 points | All | 10.2% | 3.8% |
| Same | Pick total | 2022-24 | 4942 | 5021 |
| Same | Pick total | 2025-26 | 4278 | 4339 |
| Same | Late points a pick | 2022-24 | 183.7 | 189.8 |
| Same | Late points a pick | 2025-26 | 163.7 | 165.9 |

For comparison the real picks' pick total is 4690 and their late points a pick are 185.9 (2022-24) and 166.3 (2025-26) in the real room, so the late gap in ADR 0051 turns into a lead (196.3 and 170.5).

Variants tried on the same data: a factor of 0.25 is the same as 0.5 (4959 against 4961), and adding a discount of 0.8 for players with under 30 games last season adds little (4984, but 2025-26 falls from 4407 to 4398 in the real room and nothing changes in the same room), so it is not kept.

## Alternatives considered

- **Exclude the player outright (factor 0).** A factor of 0.25 already does as well as 0.5, so the extra severity buys nothing, and a real prospect who is going to play would never be suggested.
- **Discount thin seasons (under 30 games).** Tried, adds nothing reliable (above).
- **ESPN's injury status.** Not in the player pool and not available for past seasons, so it cannot be tested in a backtest. It would need `sports_ingest` to carry it on the pool's lines, and drafts from now on to save it; it is the better signal for the live board and is left as a follow-up.
- **Turn it on by default now.** Held for the maintainer: it changes every snapshot and backtest, and the baselines in other ADRs. It is one line, `board_options: {availability: {unproven: 0.5}}` as `ReviewSource`'s default.

## Consequences

- The factor is applied after the per-position calibration, to positive points only, and a line without the games stat counts as no line. The numbers above were measured with exactly this code (re-run after code review: identical). If last season can't be read, nothing is discounted.
- Hockey only: football has no equivalent evidence, and the option is not passed for it.
- The factor was chosen on the same 76 team-seasons it is measured on; both periods and both rooms improve, but it is a single fit. Use it with the first live drafts in mind.
- A player with no stats line who does play (a real rookie) is discounted too; on the real picks that group averages 75.5 points, so the board will under-draft some of them.
- Reproduce: for each past hockey season of your own leagues, build the board with and without `availability: {unproven: 0.5}`, replay each team once on our board in each room, and average the pick total and the late points a pick by period.
