# 0025. Run the draft review and backtest for football with the hockey code, changing only what differs

- **Status:** Proposed
- **Date:** 2026-12-21
- **Issue:** #25

## Context

C2-13 asks for the draft review ([ADR 0022](0022-draft-review-by-season.md)) and the backtest
([ADR 0024](0024-backtest-simulation.md)) for football leagues, "with the same summary as hockey", and to
re-cut into smaller tickets "once hockey shows what differs". Hockey has shown it. I read the code and ran
both pages on the two football leagues on the maintainer's account (2025, and 2024 where the league existed;
numbers below are aggregates only). Almost nothing differs:

| Question | Hockey | Football | Needs work? |
|---|---|---|---|
| Season ID | the year it ends (2026 is 2025-26) | the year it starts | No: `Season` and `START_YEAR_OFFSET` handle it |
| Stats source | ESPN, with an NHL join for games | ESPN only | No: `RescoreHistory` reads ESPN's games played (stat 210) |
| Positions | C, LW, RW, D, G | QB, RB, WR, TE, K, D/ST | Yes: the review source named only hockey positions |
| Slots | flex `F`, `UTIL` | `FLEX`, `RB/WR`, `WR/TE`, `OP`, IDP | No: `ValueBoard::FLEX_SLOTS[:football]` exists, and a real league reads as QB, RB, WR, TE, D/ST, K plus FLEX |
| Games played | stat 30 | stat 210; D/ST lines carry it too | Yes: the backtest read stat 30 |
| Season length, "missed time" | 82 games, 60 flagged | 17 games (16 before 2021), 12 flagged | Yes: the review flagged under a fixed 60 |
| Goalie roles | per C2-04 | none | Skip them for football |
| 2025 projections | preseason ([ADR 0019](0019-espn-2025-26-projections-are-preseason.md)) | preseason too: no player's projected and actual lines match, and QB passing yards correlate at 0.58 | No |
| Calibration ([ADR 0045](0045-shrink-predictions-per-position.md)) | fitted on hockey | not fitted | Don't apply it |

## Decision

We will run football through the same `DraftReview`, `Backtest`, `ValueBoard` and pages as hockey. The
app shell routes both games to the same pages, and the league page links both.

**What changes**

- **Positions** come from `SportsIngest::ESPN::Read::Positions` for the game, so football shows QB, RB,
  WR, TE, K and D/ST.
- **Games played** is read from the stat each game keeps it under (hockey 30, football 210) for the
  backtest's healthy totals. The review already got it from `RescoreHistory`.
- **Missed time in the review** flags a football player with fewer games than the 12-of-17 threshold
  (`ValueBoard::MISSED_GAMES`), scaled to the season's length (11 in a 16-game season). The review takes the
  threshold as an option, so hockey keeps its 60. K and D/ST are flagged like anyone else.
- **No goalie roles** for football, and no calibration: ADR 0045's numbers were fitted on hockey, so
  football's board stays the raw blend until someone fits it.
- **Demo mode** gets an invented football draft (`web/demo/draft_review_football.json`), so the pages can be
  clicked through without cookies.

**What we don't change**

- Strategies, the three runs, healthy totals and keeper handling are the same. A pick is judged by the
  season's total points.
- The "healthy" cut stays at 80% of the season's games (13.6 of 17), which flags more football players than
  hockey players, since a missed week is a larger share of a short season. Football's own number may want
  fitting once we've seen more seasons.

## Findings on the maintainer's real leagues

> **Note (2026-12-23):** these numbers predate [ADR 0089](0089-single-slot-players-use-slot-scoring.md), which adds D/ST points- and yards-allowed scoring to every D/ST total. They have not been re-run.

Re-run on 2026-12-22 with the rules ADR 0051 added (position limits enforced, a displaced team takes our board's best player left), on 58 team-seasons (two 12-team and 10-team snake drafts, 2022-2025, aggregates only). Per team-season, points. "Lineup" is the best lineup from a team's picks under the league's starting slots (the position-count approximation; the exact one is PR 62), which matters for football because lineups are weekly and players collide for slots.

| Rules | Our board: pick total | Our board: lineup | Best overall: pick total | Best overall: lineup |
|---|---|---|---|---|
| Actual picks (reference) | 2481 | 1757 | | |
| Before: no limits, earliest-drafted replay | 2456 | 1474 | 2968 | 473 |
| After: limits, board replay | 2541 | 1650 | 2668 | 1430 |
| After, same kind added | 2506 | 1616 | 2741 | 1496 |
| After, same kind and projection | 2532 | 1632 | 2727 | 1492 |

- **The earlier finding was mostly an artifact.** With no position limits, "best overall by blended points" drafted rosters with no usable lineup (473 lineup points against 1757 for the real picks) and looked 20% ahead on pick total. With the limits it is 1430 on lineup and 8% ahead on pick total.
- **Our board beats the real picks on pick total (+2.4%) but trails them on lineup (-6.1%).** It beats the real picks 69% of the time on pick total and 59% on lineup. In the same room, with every other team also using our board: 2410 / 1715 for our board against 2332 / 1702 for the real picks.
- **Same kind does not help football** the way it does hockey (pick total 2541 to 2506), but projection ranking recovers most of it.
- Football lineups are weekly, so the lineup is the measure that decides football changes (ADR 0051 item 5); bye weeks will matter for bench value (a later follow-up, not built).

### Pick total or best lineup? (added 2026-12-22)

The maintainer asked whether the two measures reward different picks, and what each direction gives up. Football, 58 team-seasons, real room (one team on a strategy at a time, the rest as drafted), position limits on. "Bench share" is the part of the pick total that is not in the best lineup (players who never start). "Picks not in ours" is the share of a strategy's picks that our board did not make.

| Strategy | Pick total | Best lineup | Bench share of pick total | Picks not in ours |
|---|---|---|---|---|
| Our board (value) | 2541 | 1650 | 35.1% | 0% |
| Best overall by blended points | 2668 | 1430 | 46.4% | 45% |
| Our board with tiers | 2314 | 1720 | 25.7% | 44% |
| Actual picks | 2481 | 1757 | 29.2% | 67% |

Legend: pick total counts every player picked; best lineup counts only the best starting lineup the picks allow, weekly lineups being what football scores.

- **The two measures pick different players, and the difference is large.** About 45% of the picks of the pick-total board ("best overall") are not our board's picks, and it ends with 46% of its points on the bench. It gets +127 pick-total points over our board and gives up -220 best-lineup points (-13%).
- **The other direction:** tiers give up -227 pick-total points (-9%) to gain +70 best-lineup points (+4.3%, in both periods). The real picks have the best lineup of any strategy here (1757) with a pick total 60 below ours.
- **In both periods:** the order of lineup scores is the same in 2018-23 and 2024-26 (best overall lowest, then ours, tiers, real picks), and the pick-total order is the reverse for best overall against tiers.
- **What this says:** pick total rewards depth; football scores only the starters, so a pick-total board over-buys depth. No strategy here maximizes best lineup, and none is built to. The real picks come closest to the lineup measure, and our board trails them there (-6.1%) while leading on pick total (+2.4%). Changes for football should therefore be judged on the lineup (ADR 0051 item 5), and a board that optimizes the lineup directly (weekly starters, bye weeks) is the next step, not built here.
- Not measured: a hindsight-optimal lineup for a given pick total, which would bound the gap but needs the actual season's points to choose picks, so it is not a strategy anyone could use.

This ADR does **not** act on these findings; it makes football run. The gap between pick total and lineup is the follow-up question.

## Alternatives considered

- **Re-cut into smaller tickets first**, as the issue suggests. Not needed: the diff is small.
- **A separate football page or review class.** Duplicates a tested class for a handful of constants.
- **Port hockey's goalie-role logic to quarterbacks.** No evidence a role split exists in football.
- **Fit a football calibration now.** Needs several seasons of leagues scored under their own rules; a
  separate piece of work like ADR 0045.

## Consequences

- Football leagues in the app shell get a draft review and a backtest with the same summary as hockey.
- Not handled: **auction drafts** (pick order is not a draft order, so "best available at each pick" has no
  meaning) and **IDP leagues** (`ValueBoard` has the flex slots, but the pages were only run on offense plus
  K and D/ST). Neither league on the maintainer's account is either.
- A drafted player ESPN's pool has no line for that season (a few per league) shows as "ESPN player #id"
  with no points, as in hockey.
- **Follow-ups to file as `proposed`** (not filed here): fit a football calibration in ADR 0045's way; and
  close the gap between pick total and lineup (our board beats the real picks on pick total but trails on
  lineup), including bye weeks in bench value. "Why best overall beats our strategy" is answered: it was the
  missing position limits, see the findings above.
