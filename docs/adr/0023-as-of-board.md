# 0023. Build the value board as of a date from finished seasons and the frozen projection

- **Status:** Proposed
- **Date:** 2026-12-20
- **Issue:** #23

## Context

The backtest (C2-12) needs the C2-04 board as it stood just before the 2025-26 season. The board
blends ESPN's projection with past seasons ([ADR 0004](0004-projection-blend.md)), and
[ADR 0019](0019-espn-2025-26-projections-are-preseason.md) found the 2025-26 projection row is
ESPN's preseason one. ESPN stamps no date on stat rows, so "as of" has to come from the season
calendar.

## Decision

- `DraftTools::AsOf` takes a game and a date. The date must be in an offseason; it names the season
  being drafted (the next one to start). A date inside a season raises.
- **History** is a season only if it had finished by the date: hockey on 1 July after it, football
  on 1 March after it. Later seasons are dropped, never down-weighted.
- **Projection** is the row for the season being drafted only (preseason, per ADR 0019). Other
  projection seasons are dropped.
- `ProjectionBlend#blend` and `#from_pool`, and `ValueBoard#build`, take `as_of:`. The board's
  `Result#inputs` lists the date, the history seasons used and the projection source for display.
- Season start and end dates are placeholders in one table, like the other thresholds.

## Alternatives considered

- **A date filter on each stat row.** ESPN rows carry no date, so there is nothing to filter on.
- **Allow mid-season dates and pro-rate the current season.** The backtest needs only the preseason
  case; a partial season would need its own weighting decision.
- **A separate as-of board class.** Duplicates the blend and board; a keyword on both is smaller.

## Consequences

- The backtest passes `AsOf.new(:hockey, Date.new(2025, 9, 15))` and gets a board that provably
  can't see 2025-26 results.
- The seasons-finished table is approximate; a date inside the few weeks between a season's last
  game and its end date is treated as in-season and rejected.
- 2026-27 (the real draft) uses today's date the same way, so no second code path.
