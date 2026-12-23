# 0089. Score a player who can fill only one lineup slot with that slot's overrides

- **Status:** Proposed
- **Date:** 2026-12-23
- **Issue:** #89

## Context

[ADR 0003](0003-rescore-history.md) decided that slot overrides are not applied to history, "since a season
line has no lineup slot". ESPN's default football settings score D/ST points allowed and yards allowed only
through those overrides (`scoring_by_slot`), so every D/ST total, projected or actual, left them out. A
D/ST line of 40 sacks at 1 point and 3 shutouts at 5 points scored 40.0 instead of 55.0. The board, draft
review and backtest all use `RescoreHistory#rescore`.

The ADR's reason holds for a player who can sit in several slots (an RB in RB, RB/WR and FLEX), where the
slot a point was scored in is unknown. It does not hold for a D/ST, which can only fill the D/ST slot.

## Decision

`RescoreHistory#rescore` scores a line with a slot's overrides when both hold:

1. the line's position (from `defaultPositionId`) names a slot the rules override, and
2. the player's eligible slots, leaving out the bench and injured reserve, contain no other slot.

Everyone else keeps the league-wide points. This supersedes the bullet in ADR 0003 that said slot overrides
are not applied to history; `score_stats(..., slot:)` is unchanged.

## Alternatives considered

- **Hard-code D/ST.** Smallest change, but a hockey goalie or a future override on another single-slot
  position would repeat the bug.
- **Apply an override to any player eligible for the slot.** An RB eligible for FLEX would pick up FLEX's
  overrides on every stat, which are for a different lineup decision.
- **Fix it in `ScoringRules`.** The rules don't know which player is scored; the line does.

## Consequences

- D/ST totals rise wherever the league scores points or yards allowed, so every football number that
  included D/ST moves: the board, the review and the backtest. Numbers in
  [ADR 0025](0025-football-review-and-backtest.md) predate this fix and were not re-run (they need the
  maintainer's ESPN cookies).
- A line with no eligible slots listed is treated as single-slot when its position is overridden.
