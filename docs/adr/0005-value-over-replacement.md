# 0005. Value over replacement: fill the league's slots, bench by best remaining within limits

- **Status:** Accepted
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
- The bench respects the league's per-position limits, such as a cap on goalies in hockey or
  quarterbacks in football (maintainer, 2026-12-20).
- Goalies who split starts (a 1A/1B tandem) shouldn't both be flagged for missed time; goalies need
  a role instead (maintainer, 2026-12-20).
- It works for past seasons' settings (`sports_ingest#137`, merged) and any user's league. Nothing
  league-specific enters git.

The inputs are `LeagueSettings#fetch(id, season:)` (`:size` and `:roster_slots`, such as
`{"C" => 2, "LW" => 2, "RW" => 2, "D" => 4, "G" => 2, "UTIL" => 1, "BE" => 4, "IR" => 1}`) and
each player's eligible slots. The library doesn't expose eligibility yet: ESPN sends
`eligibleSlots` per player and season, but `PlayerStats` keeps only `default_position_id`. That is
requested in `sports_ingest#139`, with the per-position limits ESPN sends as
`rosterSettings.positionLimits` (also not exposed yet). A check of ESPN's public hockey pool showed eligibility does change
by season (166 players' C/LW/RW/D/G eligibility differs between 2024-25 and 2025-26), so the
season's own pool is the source.

## Decision

`DraftTools::ValueBoard` builds the board in four steps. Steps 2 and 3 model who is on a roster once
every team has drafted, only to find each position's replacement level. They aren't a draft order:
the board ranks by value, so a kicker whose best is 30 points over replacement ranks below every
running back worth more than that, even though every team will start one.

1. **Positions and slots.** A *position* is a slot that holds one kind of player: hockey C, LW, RW,
   D, G; football QB, RB, WR, TE, K, D/ST, P and the single IDP slots. *Flex* slots (hockey F and
   UTIL; football RB/WR, WR/TE, FLEX, OP, DL, DB, DP) take any player eligible for them. A per-game
   constant lists the flex slots, so an unknown `slot_<id>` is treated as a position. IR doesn't
   count toward replacement.
2. **Fill the starters, league-wide.** Take `teams × count` of each starting slot. Go down the players
   by projected points; each takes an open position slot they're eligible for (if several, the one
   with the fewest eligible players left, so a C/LW doesn't use up a scarce slot needlessly), else an
   open flex slot, else waits for the bench.
3. **Fill the bench with the best remaining players, within caps.** The `teams × BE` bench spots go
   to the players left with the most projected points, whatever their position, so a hockey bench
   leans to forwards because forwards score more (maintainer, 2026-12-20). Each position is capped in
   all (starters plus bench) at `teams × limit` where the league sets a limit, and otherwise at
   `teams × 2 × its starting slots` (a placeholder), so a football league with no QB limit doesn't
   fill its benches with quarterbacks just because they score the most. A player whose position is
   full is skipped. A multi-position player counts toward the position the starter fill would give
   them.
4. **Replacement and value.** A position's *replacement level* is the projected points of the best
   eligible player left after steps 2 and 3. A player's value is `projected_points − replacement`
   at each position they're eligible for; the board uses the **highest**, and shows that position.
   The board is sorted by value, best first.

Each row also shows **games played** for every history season the blend weights. Skaters and
football players get a **missed-games flag** when a season is under the threshold **and** the
player reached it in an earlier season shown, so depth players who never play a full season aren't
flagged every year (a read-only run flagged 917 of 1,339 hockey players without this). Thresholds
are placeholders, configurable: hockey 60 of 82, football 12 of 17, scaled down for a shorter season
such as 2020-21's 56 games. A season with unknown games played is shown
as unknown and not flagged. No number is adjusted.

**Goalies get a role per season instead of the games flag,** read with their team's other goalies
(maintainer, 2026-12-20: an injured starter can look like half of a tandem when nobody else on his
team played much either). A goalie's *share* is games played over the games each team played that
season (82, 84 from 2026-27, or fewer in a shortened season; a per-season table until
`sports_ingest#141` provides it). Teammates come from the NHL's goalie season totals for every
goalie, matched or not, which list each team a goalie played for. Per season:

1. Share of 60% or more: *starter*.
2. Otherwise, if no other goalie on his team reached 35% and he played the most games of its goalies:
   *starter* who **missed time** (flagged). This is the injured starter whose games were spread
   among backups.
3. Otherwise, 35% or more: *shared* (1A/1B). A real tandem shows as two shared goalies, unflagged.
4. Otherwise: *backup*.

A goalie is also flagged when their role drops from the season before (starter to shared or
backup), which catches a starter who got hurt while the backup took over. A goalie whose role
**rises** (backup to shared or starter, shared to starter) gets a separate, positive flag
(`role_up_seasons`) for the page to show as good news (maintainer, 2026-12-20). The 60% and 35%
cut-offs are placeholders.

A goalie traded mid-season has one NHL row for the season with all their teams, and games are not
split by team, so their teammates are every goalie on any of those teams. That can miss a tandem
on one of them; splitting by team needs game logs and is left for later. A goalie with no NHL
match has no teammates to compare, so only rules 1, 3 and 4 apply, and the row says the role is
unconfirmed.

The board also returns the replacement levels and how many players of each position were taken, so
a page can explain a value.

## Alternatives considered

- **Bench split by starter share** (each position gets bench spots in proportion to its starting
  slots). The first draft of this ADR. The maintainer pointed out it gives defensemen as much bench
  as forwards, though forwards score more and are worth more on a bench.
- **Bench by best remaining with no default cap.** Only the league's own limits. In football QBs
  often project the most points, so leagues without a QB limit would bench several per team, which
  no one does.
- **Bench by points above the position's starter cut-off** (most points over the last starter at
  that position). Sounds scarcity-aware, but it favours positions whose depth is flat, the opposite
  of drafting a thin position early. Scarcity is already in step 4: a thin RB pool drops off fast,
  so its replacement level is low and its top players' values high, whatever the bench holds.
- **Bench sized from last season's actual ESPN rosters** (count each position rostered, now readable
  for past seasons). Data-driven, but ESPN gives end-of-season rosters, after injuries and streaming,
  and a new league has none. Worth comparing against this rule later, not as the rule.
- **Replacement as the average of the next few players** rather than the first one left. Smoother,
  but one more number to tune with nothing to tune it against yet.
- **Value at the player's default position only.** Ignores the eligibility the maintainer asked for.
- **Goalie role from share of the season alone.** Needs no team data, but an injured starter whose
  games were spread among backups looks like a tandem goalie and isn't flagged (maintainer).
- **Goalie role from share of the team's goalie games.** Has the same blind spot: 40 of 82 is about
  half of the team's goalie games whether the other half went to one partner or to three call-ups.
- **One games threshold for goalies too** (60, or a lower 40). In 2025-26 only 1 of 97 goalies
  played 60 games (ESPN's public pool); any single number flags both halves of a tandem.
- **Time picks against the other teams** (take a low-ceiling position such as football D/ST late,
  but before a run on it empties the pool). The maintainer raised it on 2026-12-20. It depends on
  draft state (picks made, teams' needs, picks until your next turn), which a static board doesn't
  have. Value over replacement already pushes low-ceiling positions down, since their best players
  sit few points above replacement. The timing belongs to best-for-need suggestions (#26) on the live
  board (C2-06, #7), not here.
- **Prorate or discount injured seasons.** Ruled out by the maintainer: flag, don't adjust.

## Consequences

- C2-04's code waits on `sports_ingest#139` for eligibility and position limits. Until then the board could fall back to
  the default position, but that would change values once eligibility lands, so it waits.
- The starter fill is greedy, not an optimal assignment. With many multi-position players it can
  differ slightly from the best possible lineup; the replacement levels are an estimate anyway.
- Bench composition moves replacement levels: deeper benches at a position lower its replacement
  and raise its players' values. The default cap of twice the starting slots is a guess to check
  against real leagues' rosters (C2-11 reads them).
- Valuing at the best eligible slot can rank a player above where the fill placed them. That's the
  rule asked for; the board shows the position it used.
- The flag thresholds and the goalie role cut-offs are placeholders to tune.
- ESPN's eligibility for a past season may be its end-of-season eligibility rather than draft-day
  (`sports_ingest#139` records which). For the C2-12 backtest that could leak a little hindsight.
- A truncated player pool would make every replacement level wrong without an error (ESPN returns
  50 players to a request with no filter). The board refuses fewer players than roster spots
  (`PoolTooSmall`) and names any position left with nobody (`Result#exhausted`).
- Nothing is cached or written: the board is computed from settings and players in memory, so no
  league data reaches git.
