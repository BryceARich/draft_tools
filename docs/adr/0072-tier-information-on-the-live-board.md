# 0072. Show tiers and the cost of waiting on the live board, as information only

- **Status:** Proposed
- **Date:** 2026-12-22
- **Issue:** #72

## Context

The maintainer drafts by tiers: when a few players at a position are worth far more than the rest, you either
get one or make the ground up elsewhere. [ADR 0026](0026-tier-and-run-aware-pick-suggestions.md) found tiers a
worse *automatic* pick in hockey, so the board shows the information and leaves the choice to the person.

## Decision

- At each position with a starting slot, the players left are grouped into tiers: a tier ends where the gap to
  the next player is at least 2 times the median gap among the position's top 12. The factor is a placeholder; no
  tier cut was ever tuned.
- The lists the board already has show it: rows in the same tier share a shade (alternating between tiers),
  and the last player before a drop-off has a heavier rule under him, with the size of the drop on hover.
  Tiers are per position, so a flex player takes the shade of the position he is listed under.
- Each position column also says what waiting costs from the user's team's next turn: the best value left,
  less the value expected to be left, from how many of the position the room is expected to take (its share of
  recent picks blended with its share of open roster demand). The arithmetic is `CostOfWaiting`, shared with the
  backtest's `:tiers` ranking rather than copied.
- `TierView` is a read-only view over `LiveDraft`; nothing picks a player from it, and `Backtest` is unchanged
  in behaviour (its specs pass untouched).

## Alternatives considered

- **A tier tag or a separate section.** More to read than shading in the lists the person already scans.
- **Order the columns by the cost of waiting** (#73 suggested it once tiers existed). Not done here: it changes
  what the person sees first on the strength of a number the backtest found unhelpful as an automatic rule. A
  small follow-up if the maintainer wants it.
- **Copy the helpers.** The ticket asked for them to be shared; they now live in `CostOfWaiting`.

## Consequences

- The tier cut is a guess (2x the median gap): if it looks wrong on real leagues, tune the factor in one place.
- Cost of waiting is shown only with a team chosen, a later turn left and an open slot at the position. When the
  team is on the clock the line reads "Passing this pick, then N picks", measured to the turn after this one;
  on the team's last pick there is none.
