# 0004. Projection blend: weighted average, renormalised per player

- **Status:** Proposed
- **Date:** 2026-12-20
- **Issue:** #4

## Context

C2-03 needs one projected-points number per player. Inputs are ESPN's projected season totals
(`PlayerPool#projected_stats`, `sports_ingest` M4-04, ADR 0035 there) and the last N seasons'
rescored actuals ([ADR 0003](0003-rescore-history.md)). The issue asks for configurable weights
per season.

## Decision

- `DraftTools::ProjectionBlend` takes a `weights` hash: `:projection` for ESPN's projection of the
  season, and `1, 2, 3...` for seasons back. Default `{projection: 0.5, 1 => 0.3, 2 => 0.15, 3 => 0.05}`,
  a starting point to tune against the maintainer's sheet, not a researched figure.
- Projections are raw stat lines like the actuals, so both are scored by the same `RescoreHistory`
  under the same `ScoringRules`. Rule sets are never mixed.
- The blend is the weighted average of the components a player has, with weights **renormalised over
  those components**. A rookie is his projection, and a player with no projection is his history; a
  missing component doesn't pull the number toward zero. `Blended#weights` shows the shares used.
- Totals are blended as they are, not per game, matching ADR 0003 (`points` is never prorated).
  `Blended#components` and `#sources` expose each input so C2-04 can reason about injury seasons or
  `:espn` fallbacks (lower confidence than `:nhl`) without the blend guessing.
- `from_pool` fetches only what the weights use: no projection request at weight 0, and history
  only as far as the largest positively weighted season.

## Alternatives considered

- **Treat a missing component as 0.** Penalises rookies and anyone ESPN doesn't project.
- **Blend points per game, then scale.** Needs a games assumption for the season ahead. Not asked
  for, and games played stays visible for a later issue.
- **Weights as a list by position.** Same thing with a less readable key, and it can't say
  "projection" apart from "last season".
- **Down-weight `:espn` hockey fallbacks automatically.** A tuning choice without data behind it yet.

## Consequences

The result is in rescored points, so C2-04 (value over replacement) reads `projected_points`
directly. The default weights are untested against real data (the sheet is licensed and outside the
repo); the maintainer should sanity-check a few players by hand.
