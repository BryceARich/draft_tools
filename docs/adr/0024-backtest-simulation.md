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

We will **replay one team at a time**. For each team T, everyone else's picks stand as they were
made, and T's own picks are replaced in turn, so later choices see T's earlier replacements:

- **Our board:** at each of T's turns, take the best available by the C2-14 board (value over
  replacement, blended from seasons before the draft season), for a slot T still needs: starting
  slots minus T's earlier replacement picks, eligibility from ESPN's slots. If no needed slot has anyone
  available, take the best overall.
- **League order:** at each of T's turns, take the available player who went earliest in the real
  draft. This is the bar a "draft by the room's consensus" manager would hit, and it differs
  from the manager's own picks as soon as T's replacements change who is left.
- **Actual:** T's real picks.

A player an earlier replacement of T already took is unavailable; a player taken in the real draft
before T's turn is unavailable. Keepers stand, and are neither replaced nor scored. Each pick is
scored by the player's regular-season points that season (ADR 0022), and the league summary adds
up each strategy's points over all teams. The page also shows, per real pick, the best
available overall and the best for each open slot, scored the same way.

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
