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
- **Real:** the picks actually made (the baseline, not a strategy).

**Runs**

1. **One team at a time.** Team T uses a strategy; all other teams take their real picks. If T's
   replacements take a player another team really picked later, that team falls back to highest
   drafted.
2. **Opponents simulated.** Team T uses a strategy and every other team uses an opponent mode set
   by the maintainer: ours, highest drafted, or ours without the slot-need rule (best overall by blended points). This tests our strategy
   against rooms that draft differently.
3. **Everyone uses ours.** All teams, for the league's team count, draft with our strategy as if
   they all drafted well. It shows what our board is worth when nobody outdrafts it, and how much
   draft position matters.

The summary compares totals per team and strategy across runs. The page also shows, per real pick,
the best available overall and the best for each open slot, scored the same way.

### ESPN's recommendation is folded into ours

ESPN's pre-draft ranking and live "recommended" list can't be read back for 2025: the public ADP is flat
(230.0 for every player, [ADR 0019](0019-espn-2025-26-projections-are-preseason.md)), I found no rank field
in the public player list, and the live list isn't stored. The stand-in is ESPN's frozen preseason
projection, ranked by projected points.

**Checked against our numbers (2026-12-21).** On ESPN's public 2025-26 pool, ranking 329 skaters
by ESPN's projected points versus by our blend of that projection and the last three seasons at
the default weights (0.5, 0.3, 0.15, 0.05), both in plain points, not any league's scoring:

| Measure | Result |
|---|---|
| Spearman rank correlation | 0.97 |
| Overlap of top 24 / 60 / 120 / 200 | 22 / 55 / 107 / 184 |
| Median rank gap | 12 places |

They agree on about 9 of 10 top-60 players. So an ESPN-projection opponent would repeat our
blend, and we **don't build it as a separate mode**. Rooms that draft by projected points are
covered by the "ours without slot-need" mode. What does differ is value over replacement and slot
need, which both are ours and not ESPN's, so those are what the other modes test. This
used goalies out and plain points, so it's a ceiling on agreement, not league-exact; the check is
repeatable with the public pool and no cookies.

## Alternatives considered

- **Judge each real pick alone, with no replay.** Simplest, but makes the draft-order bar equal the
  actual picks, so it cannot show a difference.
- **Only the one-team replay, others fixed.** Can't show how a strategy does against differently drafting rooms.
- **Use ESPN ADP.** Its public 2025-26 values are gone (ADR 0019).

## Consequences

- The bar the maintainer set, "our board outscores the league's draft order", has a defined meaning.
- A team's replay depends on who the others really took, so a bad real pick by a neighbour moves the
  numbers; the page notes that.
- The point sum ignores that a replacement pick could be an injured player already known by then; it is
  hindsight about outcome only, never about inputs.
- Needs: the C2-14 board built per pick or once for the preseason (once, since nothing in the board
  changes during the draft), eligibility per player, and each player's season points.
