# 0003. Rescore history from raw stat lines

- **Status:** Proposed
- **Date:** 2026-12-19
- **Issue:** #3

## Context

C2-02 needs fantasy points for the last N seasons under this year's rules. `sports_ingest`
(`PlayerPool#actual_stats`, M4-03) returns raw stat lines keyed by ESPN stat ID, not ESPN-applied
points, so last year's league rules can't leak into the totals.

## Decision

- `DraftTools::RescoreHistory` scores each stat line as the sum of stat value times
  `ScoringRules#points`, and returns one `Season` struct per player per season (total plus
  per-stat breakdown).
- The lookback is `DEFAULT_LOOKBACK = 3`, overridable per call with `last:` or `seasons:`. The
  library's limit on how far ESPN keeps data, and its `NotFound` error, pass through.
- Stat IDs the library can't name are left out of the total. Rules can't score them anyway, because
  `ScoringRules` raises on an unnamed scored ID.
- Lines for a different game than the rules raise `ArgumentError`.
- Slot overrides are not applied to history, since a season line has no lineup slot. `score_stats`
  takes `slot:` for callers that know one.

## Alternatives considered

- **Use ESPN's own applied points.** They reflect the league's old rules, not this year's.
- **A persisted lookback setting now.** There is no app or settings store yet (C2-05); a constant
  and a keyword suffice.

## Consequences

The "TOT" check against the maintainer's sheet needs that sheet's data, which stays outside the repo,
so specs use invented numbers and the real comparison is a manual step.
