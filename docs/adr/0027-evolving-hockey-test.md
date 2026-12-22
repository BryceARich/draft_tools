# 0027. Test whether Evolving-Hockey GAR predicts fantasy points

- **Status:** Proposed
- **Date:** 2026-12-22
- **Issue:** #27

## Context

Issue #27 asks whether Evolving-Hockey's goals above replacement (GAR) predict ESPN fantasy points better than the current blend. The blend already carries the per-position shrink of [ADR 0045](0045-shrink-predictions-per-position.md). Evolving-Hockey data is licensed to the maintainer, so it stays in `~/.draft_tools/licensed/evolving_hockey/` and this ADR reports aggregates only.

## Decision

**Do not add GAR to the board.** On the maintainer's past drafts it adds no predictive power, so nothing is built. No code changes with this ADR.

## How it was tested

The top 300 projected players for each of the maintainer's draft seasons 2022 to 2026 (1,500 player-seasons, one league), joined by name and position group to the Evolving-Hockey skater and goalie files, 91 to 96% found each season. For each draft the feature is the player's GAR in the season before it (and the season before that), taken from files already complete at draft time. The target is the points he scored that season. The fit is a least-squares line per position group, fitted on 2022-24 and scored on 2025-26 (mean absolute error, points a player). "Blend only" uses just the board's projection.

| Model | All, 2022-24 (fit) | All, 2025-26 (held out) | Forwards, held out | Defensemen, held out | Goalies, held out |
|---|---|---|---|---|---|
| Blend only | 58.2 | 43.9 | 44.4 | 33.4 | 64.9 |
| Blend plus GAR, last season | 58.4 | 45.3 | 45.2 | 35.0 | 73.3 |
| Blend plus GAR, last two seasons | 58.4 | 46.8 | 47.4 | 37.0 | 75.4 |

The correlation between last season's GAR and how far a player lands from his projection is 0.02 overall (forwards 0.02, defensemen -0.02, goalies 0.04). Adding GAR does not help on the fitting seasons and makes the held-out error worse, because the blend already contains what the season before showed.

## Consequences

- Nothing is added to the board, and no licensed data enters the repo.
- **Not tested:** GAR's components (even-strength offence, power play, defence) and a multi-season GAR trend. The total showed no relationship at all, so the components are unlikely to rescue it, but they were not run; reopen only if the maintainer wants that.
- The goalie importer's new GAR columns (sports_ingest PR 150) stay available for any later test.

## Alternatives considered

- **Add GAR to the blend as a feature.** Rejected: worse held-out error in every position group.
- **Use GAR only for goalies.** Rejected: goalies are the group it hurt most (64.9 to 73.3).
