# 0003. Rescore history from raw stat lines

- **Status:** Accepted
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
- **Hockey takes what the NHL publishes from the NHL**, the canonical source, not ESPN. `from_pool`
  with `nhl:` (`NHL::SeasonStats`) and `player_map:` (`ESPN::PlayerMap`) joins each ESPN line to the
  NHL's regular-season row by canonical ID and overrides the stats in `NHL_FIELDS` (goals, assists,
  plus/minus, PIM, power-play and short-handed totals, GWG, shots, goalie wins, saves and so on). PPA,
  SHA and saves are derived from NHL totals. Hits, blocks, faceoff counts and similar stay ESPN's
  because the NHL's summary tables don't carry them. A player the map can't match keeps ESPN's
  numbers, and `Season#source` says which (`:nhl` or `:espn`). Football is ESPN-only.
- Stat IDs the library can't name are left out of the total. Rules can't score them anyway, because
  `ScoringRules` raises on an unnamed scored ID.
- Lines for a different game than the rules raise `ArgumentError`.
- Slot overrides are not applied to history, since a season line has no lineup slot (superseded for
  single-slot players by [ADR 0089](0089-single-slot-players-use-slot-scoring.md)). `score_stats`
  takes `slot:` for callers that know one.

## Alternatives considered

- **Use ESPN's own applied points.** They reflect the league's old rules, not this year's.
- **A persisted lookback setting now.** There is no app or settings store yet (C2-05); a constant
  and a keyword suffice.
- **ESPN for all hockey stats.** Simpler, but ESPN's player pool is a derived copy of the NHL's.
- **NHL only.** Can't score hits, blocks or faceoffs, which many leagues use.

## Consequences

The "TOT" check against the maintainer's sheet needs that sheet's data, which stays outside the repo,
so specs use invented numbers and the real comparison is a manual step.
