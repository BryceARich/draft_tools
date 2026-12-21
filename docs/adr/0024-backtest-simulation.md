# 0024. Backtest by replaying each team's own picks against the real draft

- **Status:** Proposed
- **Date:** 2026-12-21
- **Issue:** #24

## Context

C2-12 compares, over a past draft, a manager's actual picks with what our board and "the league's own
draft order" would have picked, in rescored 2025-26 points. Two things in the issue don't work as
written:

- **"Best available by the league's draft order" is circular.** At pick *n*, every player taken at *n* or later is
  still available, and the earliest-taken of them is the player actually picked at *n*. So a
  draft-order bar that is only checked against the real state always equals the manager's own pick.
- **Judging each pick alone ignores the effect on the next one.** A different pick changes who is
  left for that team's later picks.

## Decision (proposed)

A backtest is a **simulated draft**: every team has a strategy, picks go in the real draft's order,
each pick takes the best player left under that team's strategy, and a player is gone once anyone
takes him. Keepers stand. Each pick is scored by the player's regular-season points that season
([ADR 0022](0022-draft-review-by-season.md)); a team's total is the sum of its picks.

**Strategies**

- **Ours:** best available by the C2-14 board for a slot the team still needs (starting slots minus
  its earlier picks, eligibility from ESPN's slots); if no needed slot has anyone left, the best
  overall.
- **Highest drafted:** the player who went earliest in the real draft among those left.
- **ESPN's recommendation:** the player ESPN ranks highest among those left.
- **Real:** the picks actually made (the baseline, not a strategy).

**Runs**

1. **One team at a time.** Team T uses a strategy; all other teams take their real picks. If T's
   replacements take a player another team really picked later, that team falls back to highest
   drafted.
2. **Opponents simulated.** Team T uses a strategy and every other team uses an opponent mode set
   by the maintainer: ours, highest drafted, or ESPN's recommendation. This tests our strategy
   against rooms that draft differently.
3. **Everyone uses ours.** All teams, for the league's team count, draft with our strategy as if
   they all drafted well. It shows what our board is worth when nobody outdrafts it, and how much
   draft position matters.

The summary compares totals per team and strategy across runs. The page also shows, per real pick,
the best available overall and the best for each open slot, scored the same way.

### ESPN's recommendation: what 2025 data has

- ESPN's public 2025-26 ADP is flat (230.0 for every player, [ADR 0019](0019-espn-2025-26-projections-are-preseason.md)),
  so ESPN's pre-draft ranking can't be read from it. A quick check of the public player list found
  no rank field either (not exhaustive).
- ESPN's live "recommended" list during a draft isn't stored anywhere we can read afterwards.
- **Stand-in:** the preseason projection row ESPN keeps (ADR 0019), ranked by projected points
  under the league's scoring. It is ESPN's own math, so it shows where its numbers differ from
  ours, but it is a reconstruction, not the real recommendation, and the page says so. Real ESPN
  ranks are used for seasons where a dated snapshot saved them (`sports_ingest` M7-01).

## Alternatives considered

- **Judge each real pick alone, with no replay.** Simplest, but makes the draft-order bar equal the
  actual picks, so it cannot show a difference.
- **Replay a full draft with every team using the strategy.** Mixes in how the other 11 managers would react; the
  result says little about one manager's skill.
- **Use ESPN ADP.** Its public 2025-26 values are gone (ADR 0019).

## Consequences

- The bar the maintainer set, "our board outscores the league's draft order", has a defined meaning.
- A team's replay depends on who the others really took, so a bad real pick by a neighbour moves the
  numbers; the page notes that.
- The point sum ignores that a replacement pick could be an injured player already known by then; it is
  hindsight about outcome only, never about inputs.
- Needs: the C2-14 board built per pick or once for the preseason (once, since nothing in the board
  changes during the draft), eligibility per player, and each player's season points.
