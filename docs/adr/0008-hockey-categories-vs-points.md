# 0008. Hockey valuation: points leagues only, categories deferred

- **Status:** Proposed
- **Date:** 2026-12-20
- **Issue:** #8

## Context

ESPN hockey leagues score either by **points** (each stat has a value, the format `ScoringRules` and
the C2-04 board are built on) or by **head-to-head categories** (each team wins or loses each
category in a week). Value over replacement ([ADR 0005](0005-value-over-replacement.md)) needs one
number per player. In points leagues the number is projected fantasy points. Categories have no such
number: a player's worth depends on which categories your roster is weak in, so boards usually
use z-scores per category summed across categories, which ignores that interaction.

Everything built so far (rescoring, blend, board, draft review) assumes points. The issue asks
whether to support categories too. The maintainer's league format decides the answer, and it is not
recorded in the repo (and league settings must not be committed).

## Decision (proposed)

We will support **points leagues only** for now. A categories league is detected from the ESPN
settings (`scoringType` other than points) and the app shows a clear "categories leagues are not
supported" message instead of a points board that would be wrong.

Acceptance criteria, read as: the decision is in this ADR, and the board supports the chosen
format (points, already built); the only code is the detection and message.

## Alternatives considered

- **Add z-score categories valuation.** Needs category lists, per-category scaling, and a decision on
  rate stats (GAA, SV%) and on weighting. A sizeable feature with no user yet, if the league is points.
- **Support both behind one `ValueBoard` interface.** Same cost, plus a risk of bending the points
  model to fit.
- **Do nothing and let a categories league show a points board.** Wrong numbers with no warning.

## Consequences

- No new valuation code until a categories league is actually drafted. A later issue can add it
  without changing the points path.
- If the maintainer's league is categories, this ADR flips: valuation becomes the next ticket.
