# 0074. Discount players with no stats last season

- **Status:** Proposed
- **Date:** 2026-12-22
- **Issue:** #74

## Context

The board's late picks (rounds 11-22) hold a tail of players who score under 20 points: in the late-round re-check in [ADR 0051](0051-bench-and-goalie-valuation.md) (a pending PR when this was written) 10% of our late picks against 2% of the real picks (all teams), though the board projected them near 199 points. This ADR looks for what those players have in common that the board can know on draft day.

ESPN's injury status is not usable for this yet: `sports_ingest` reads it only from current rosters (`Rosters`), not from the player pool, and not for past seasons, so a backtest cannot see it. What the pool does carry for every past draft is the stat lines of the seasons before. So the test uses those. #74 stays open for the injury-status part.

## Findings

Our late picks in the real room by what the board could see last season (76 team-seasons, drafting shape on, aggregates only):

| Period | Last season | Our late picks | Share | Points a pick | Under 20 points | Real picks: share, points a pick |
|---|---|---|---|---|---|---|
| 2022-24 | No stats line | 33 | 6.1% | 15.8 | 91% | 0.9%, 109.1 |
| 2022-24 | Under 30 games | 11 | 2.0% | 152.5 | 45% | 5.9%, 147.0 |
| 2022-24 | 30-59 games | 205 | 38.0% | 194.5 | 0.5% | 43.1%, 184.8 |
| 2022-24 | 60+ games | 291 | 53.9% | 200.7 | 4% | 50.0%, 192.9 |
| 2025-26 | No stats line | 33 | 8.9% | 4.0 | 97% | 1.3%, 41.9 |
| 2025-26 | Under 30 games | 1 | 0.3% | 113.2 | 0% | 3.5%, 146.1 |
| 2025-26 | 30-59 games | 50 | 13.4% | 167.3 | 2% | 16.9%, 190.0 |
| 2025-26 | 60+ games | 288 | 77.4% | 172.8 | 4% | 78.2%, 164.3 |

- **Two thirds of our late busts** (under 20 points) are players with no stats line last season: 67% over both periods (71% in 2025-26, 62% in 2022-24). The rest are spread over the 60+ games group (about 4% of it), which this option does not touch.
- **The 66 flagged picks are only 10 distinct players**, 6 in 2022-24 and 5 in 2025-26 (one in both). The 66 picks are spread over 76 team-seasons but the same few players come up again and again, so the evidence is ten players, not 66 independent ones.
- The blend has no history for them and falls back to ESPN's projection, which is high. The real picks rarely take them (about 1%).

## Decision

We will add an `availability:` option to `ValueBoard`, off by default: `{unproven: 0.5}` multiplies the points of a player who has not played a game in the seasons it looks at by 0.5. `seen_in:` is required and picks those seasons: `:last_season` or `:history` (any of the three before). It has no default so that the choice, which touches ADR 0041, is made on purpose; a missing or misspelled value raises. `ReviewSource` takes it through `board_options:` for hockey and works out who has played from the lines it already fetches. If the seasons can't be read, nothing is discounted. `Result#unproven` lists the players cut; nothing on the board page shows it yet.

Hockey, 76 team-seasons, one team on our board at a time, drafting shape on. Real room: the other teams draft as they did. Same room: every other team drafts by our board. Late = rounds 11-22. Columns are 2022-24, 2025-26 and all.

| Room | Measure | Before | No games last season | No games in any of the 3 seasons before |
|---|---|---|---|---|
| Real | Pick total | 5224 / 4203 / 4807 | 5343 / 4407 / 4961 | 5283 / 4214 / 4847 |
| Real | Late points a pick | 186.0 / 157.0 / 174.2 | 196.3 / 170.5 / 185.8 | 190.7 / 157.4 / 177.1 |
| Real | Late picks under 20 points | 8.9 / 12.1 / 10.2 % | 3.9 / 3.8 / 3.8 % | 6.3 / 12.1 / 8.7 % |
| Same | Pick total | 4942 / 4278 / 4671 | 5021 / 4339 / 4743 | 4968 / 4282 / 4688 |
| Same | Late points a pick | 183.7 / 163.7 / 175.5 | 189.8 / 165.9 / 180.1 | 185.2 / 164.0 / 176.5 |
| Same | Late picks under 20 points | 5.7 / 2.7 / 4.5 % | 2.2 / 1.6 / 2.0 % | 5.0 / 2.7 / 4.1 % |

Without the drafting shape (the live board has no such option), the real room is: pick total 5176 / 4175 / 4768 before, 5298 / 4362 / 4916 with no games last season, 5241 / 4183 / 4810 with no games in any of the three seasons; late points a pick 186.7 / 153.3 / 173.1, 195.7 / 165.6 / 183.4 and 189.2 / 153.6 / 174.7. The same room gives the same picture (4940 / 4278 / 4670, 5019 / 4339 / 4741, 4961 / 4277 / 4682). The result does not depend on the shape.

- **No games last season improves every row in both periods and both rooms.** It is **promising but not independently confirmed**: the factor was chosen and measured on the same drafts, and 10 players carry it.
- **Where the gain comes from.** In 2025-26, 32 of the 33 flagged picks had played in an earlier season, so almost all of that period's gain is from the veterans who missed last year: the last-season version gains 204 points a team-season there (4203 to 4407) and the history version 11 (4203 to 4214). In 2022-24 the history version gains 59 (5224 to 5283) and the last-season version 119.
- **Why the history version was rejected for now:** it improves 2022-24 but is too small to matter in 2025-26: one flagged pick and one distinct player (4 players over both periods, 21 picks), against 33 picks and 5 players for the last-season version, so it fails the "improves both periods" bar. It covers about a fifth of the busts and stays inside ADR 0041.
- **Rounds 1-10.** [ADR 0051](0051-bench-and-goalie-valuation.md) wants no loss before round 11. Real room, drafting shape on, points a team-season in rounds 1-10 (before, then last-season version): 2991.1 to 2987.0 in 2022-24 (-4.1, about 0.1%) and 2319.6 to 2360.9 in 2025-26 (+41.3); same room 2737.6 to 2743.1 (+5.5) and 2314.2 to 2347.8 (+33.6). So one cell loses about 4 points a team-season, a tiny loss (0.1%); the history version is +3.4 and +5.6 in the real room and +8.5 and 0 in the same room.
- **Whether to also discount a returning veteran who missed last year is left to the maintainer.** [ADR 0041](0041-expected-games-override.md) decided against automatic injury adjustments; the last-season version does exactly that for a veteran with a missed year (one such player fell from 4th to 240th on the board). Only the history version stays inside ADR 0041.
- For comparison the real picks' pick total is 4690 and their late points a pick are 185.9 (2022-24) and 166.3 (2025-26) in the real room.

## Alternatives considered

- **Exclude the player outright (factor 0).** A factor of 0.25 gave the same result as 0.5 (4959 against 4961), so extra severity buys nothing.
- **Discount thin seasons (under 30 games).** Tried; adds nothing reliable (4984 against 4961 in all, and 2025-26 slightly down), so it is not kept.
- **ESPN's injury status.** Not in the player pool and not available for past seasons, so it cannot be tested in a backtest. It would need `sports_ingest` to carry it and drafts from now on to save it. It is the better signal for the live board and is left under #74.
- **Turn it on by default now.** Held for the maintainer: it changes every snapshot and backtest and the baselines in other ADRs. It is one line, `board_options: {availability: {unproven: 0.5, seen_in: ...}}` as `ReviewSource`'s default.

## Consequences

- Hockey only: football has no equivalent evidence, and the option is not passed for it.
- The factor is applied after the per-position calibration, to positive points only, and a player with a line but no games counts as unproven. If the seasons can't be read, nothing is discounted. The numbers above were measured with exactly this code.
- **The board must show who was cut before the option is ever turned on.** `Result#unproven` has the list but no page shows it, and a discounted player is only lower, not marked; showing it (a flag on the row and a line on the board page) is a condition for the default flipping, and is filed as #88.
- A player with no stats line who does play (a real rookie) is discounted too; the real picks' version of this group averages 75.5 points, so the board will under-draft some of them. The discounted player is still on the board, only lower.
- It has not been combined with the goalie weights (PR 66, unmerged). Both change points before values are computed, so they can stack; the combination is untested.
- Reproduce: for each past hockey season of your own leagues, build the board with each setting, replay each team once on our board in each room, and average the pick total, the late points a pick and the share of late picks under 20 points by period.
