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

Aggregates for the 2025 season, two 12-team snake drafts, league totals in points (no names, IDs or rosters):

| Strategy | League A | League B |
|---|---|---|
| Actual picks | 29,808 | 28,126 |
| Our board, for slots still needed | 32,670 (+10%) | 31,401 (+12%) |
| Best overall by blended points | 40,907 (+37%) | 38,018 (+35%) |
| Earliest drafted | 29,808 | 28,126 |
| Everyone drafts ours | 30,600 (+3%) | 29,095 (+3%) |

Our board beats the real picks one team at a time, as it did in hockey. But "best overall by blended
points" beats the board by far more than the board beats the draft, and when every team drafts ours the
league total is only 3% above the real one. This ADR does **not** act on that: it may mean the slot-aware
value logic costs football points, or that one team's edge in the replay mostly comes from the other eleven
teams being left as they drafted. It is a follow-up question, not part of running football.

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
- **Follow-ups to file as `proposed`** (not filed here): fit a football calibration in ADR 0045's way; find
  out why best-overall beats our slot-aware strategy in football.
