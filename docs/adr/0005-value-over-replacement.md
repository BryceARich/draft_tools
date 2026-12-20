# 0005. Value over replacement: fill the league's slots, bench by starter share

- **Status:** Proposed
- **Date:** 2026-12-20
- **Issue:** #5

## Context

C2-04 turns `ProjectionBlend#projected_points` ([ADR 0004](0004-projection-blend.md)) into a ranked
value board for a points league: each player's value over a replacement-level player at their
position. The maintainer agreed these rules on 2026-12-20:

- Replacement level comes from the league's roster slots and team count, **bench included**.
- A player eligible at more than one position is valued at their **best** slot, using the slots they
  were eligible for **that season**.
- Games played is shown, and a player who missed significant time is **flagged, not adjusted**
  (placeholder: under 60 games). The maintainer judges whether they come back.
- It works for past seasons' settings (`sports_ingest#137`, merged) and any user's league. Nothing
  league-specific enters git.

The inputs are `LeagueSettings#fetch(id, season:)` (`:size` and `:roster_slots`, such as
`{"C" => 2, "LW" => 2, "RW" => 2, "D" => 4, "G" => 2, "UTIL" => 1, "BE" => 4, "IR" => 1}`) and
each player's eligible slots. The library doesn't expose eligibility yet: ESPN sends
`eligibleSlots` per player and season, but `PlayerStats` keeps only `default_position_id`. That is
requested in `sports_ingest#139`. A check of ESPN's public hockey pool showed eligibility does change
by season (166 players' C/LW/RW/D/G eligibility differs between 2024-25 and 2025-26), so the
season's own pool is the source.

## Decision

`DraftTools::ValueBoard` builds the board in four steps.

1. **Positions and slots.** A *position* is a slot that holds one kind of player: hockey C, LW, RW,
   D, G; football QB, RB, WR, TE, K, D/ST, P and the single IDP slots. *Flex* slots (hockey F and
   UTIL; football RB/WR, WR/TE, FLEX, OP, DL, DB, DP) take any player eligible for them. A per-game
   constant lists the flex slots, so an unknown `slot_<id>` is treated as a position. IR doesn't
   count toward replacement.
2. **Fill the starters, league-wide.** Take `teams × count` of each starting slot. Go down the players
   by projected points; each takes an open position slot they're eligible for (if several, the one
   with the fewest eligible players left, so a C/LW doesn't use up a scarce slot needlessly), else an
   open flex slot, else waits for the bench.
3. **Fill the bench by starter share.** Split `teams × BE` across positions in proportion to each
   position's starting slots (flex slots counted toward the positions that filled them), rounded so
   the shares add up. Each position's share goes to its best players not yet taken.
4. **Replacement and value.** A position's *replacement level* is the projected points of the best
   eligible player left after steps 2 and 3. A player's value is `projected_points − replacement`
   at each position they're eligible for; the board uses the **highest**, and shows that position.
   The board is sorted by value, best first.

Each row also shows **games played** for every history season the blend weights, and a
**missed-games flag** when any of those seasons is under the threshold. Thresholds are a
per-game setting with placeholder defaults: hockey skaters 60, hockey goalies 40, football 12. A
season with unknown games played is shown as unknown and not flagged. No number is adjusted.

The board also returns the replacement levels and how many players of each position were taken, so
a page can explain a value.

## Alternatives considered

- **Bench filled by best remaining player, any position.** Simpler, but in a points league it fills
  every bench with skaters and leaves goalies (or QBs) looking scarcer than any league's rosters show.
- **Bench sized from last season's actual ESPN rosters** (count each position rostered, now readable
  for past seasons). Data-driven, but ESPN gives end-of-season rosters, after injuries and streaming,
  and a new league has none. Worth comparing against this rule later, not as the rule.
- **Replacement as the average of the next few players** rather than the first one left. Smoother,
  but one more number to tune with nothing to tune it against yet.
- **Value at the player's default position only.** Ignores the eligibility the maintainer asked for.
- **Prorate or discount injured seasons.** Ruled out by the maintainer: flag, don't adjust.

## Consequences

- C2-04's code waits on `sports_ingest#139` for eligibility. Until then the board could fall back to
  the default position, but that would change values once eligibility lands, so it waits.
- The starter fill is greedy, not an optimal assignment. With many multi-position players it can
  differ slightly from the best possible lineup; the replacement levels are an estimate anyway.
- Valuing at the best eligible slot can rank a player above where the fill placed them. That's the
  rule asked for; the board shows the position it used.
- The flag thresholds and the goalie and football numbers are placeholders to tune.
- ESPN's eligibility for a past season may be its end-of-season eligibility rather than draft-day
  (`sports_ingest#139` records which). For the C2-12 backtest that could leak a little hindsight.
- Nothing is cached or written: the board is computed from settings and players in memory, so no
  league data reaches git.
