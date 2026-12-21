# 0051. Value bench players and goalies by role, and enforce roster limits in the backtest

- **Status:** Proposed
- **Date:** 2026-12-21
- **Issue:** #51

## Context

The backtest ([ADR 0024](0024-backtest-simulation.md)) replays the maintainer's real hockey drafts
against the board, one team at a time against the real room. Over 10 league-seasons (two leagues, five
seasons each, 5 to 10 teams, 22 rounds), the board beats the maintainer's picks in rounds 1-10 and
trails them in rounds 11-22:

| Points per pick | Rounds 1-10 | Rounds 11-22 |
|---|---|---|
| Maintainer's real picks | 262 | 201 |
| Our board, for slots still needed | 277 | 167 |

(Both columns are under today's replay rule for a team whose real pick our strategy took; see the
findings, where that rule turns out to explain much of the late gap.)

In rounds 19 and later the board takes a goalie 53% of the time (the maintainer 8%), and drafts 4.8
goalies a team (the maintainer 4.0). The league's limit is 4 goalies a roster. Only aggregates over
the 10 league-seasons are shown here; no league or player data is in this ADR. Calibration
([ADR 0045](0045-shrink-predictions-per-position.md)) and tiers (ADR 0026 in
PR 47, not yet beating the board) are context; this ADR changes neither.

The maintainer's drafting shape: as many goalies as the limit allows, the fewest defensemen the
starting slots need, and every utility and bench spot a forward unless a defenseman outperforms all
the remaining forwards.

The maintainer offered three explanations to test:

1. With 32 NHL teams and 6-12 fantasy owners there are few clear starters, so he drafts his goalies
   early: a clear starter against a tandem is a big jump, and a clear backup is worth far less.
2. A roster holds at most 4 goalies, so the board must never exceed that.
3. In his league's current settings a depth forward out-produces a depth defenseman, so he prefers
   unscored bench forwards to rotating defensemen.

## Findings

All numbers are from the 10 league-seasons above. Goalie role is the share of a team's games a goalie
played: starter at 60% or more, shared from 35%, backup below ([ADR 0005](0005-value-over-replacement.md)).

**The roster limit was not enforced (explanation 2 is right, and it was a bug).** `Backtest` never
received the league's `position_limits`. `:ours` fills open starting slots, then falls back to the
best value overall, which ignores the 4-goalie limit; `pick_views` does the same. The board itself
([`ValueBoard`](../../lib/draft_tools/value_board.rb)) does take the limit. PR 53 added it to the
backtest and PR 54 fixed it so ESPN's bench, reserve and flex entries in a player's eligibility don't
count as unlimited positions. Every number below is from the backtest with both in:

| | Goalies a team | Goalie share, round 19+ | Rounds 11-22, points per pick |
|---|---|---|---|
| Before PR 53 | 4.8 | 53% | 167 |
| With the limit enforced | 3.6 | 23% | 168 |

(A *keeper* here is a pick ESPN flags `keeper` in a draft: a player kept from last season, placed on
his team before the draft. None of the maintainer's leagues has one in any of the seasons tested, so
keepers changed none of these numbers; the limit code counts them for leagues that do.)

So the cap explains the excess goalies, but only about a twentieth of the late-round gap: the real
deficit is not goalie overdrafting.

**Goalie role matters a lot (explanation 1 is supported).** Goalies by last season's share:

| Role | A season, all leagues | Mean points | Left undrafted |
|---|---|---|---|
| Starter | about 19 | 291 | 34% |
| Shared | about 27 | 174 | 70% |
| Backup | about 31 | 78 | 91% |

A starter is worth about 1.7 shared goalies and 3.7 backups. A league of 5 to 10 teams needs 10 to 20
starting goalies against about 19 clear starters, so starters are not as scarce as the maintainer
assumes in the smallest leagues; in the 10-team ones they run out. His goalies, ranked by points, score
346, 310, 245 and 190; the room's score 315, 239, 157 and 141. His third and fourth goalies are
mostly starters or leading tandem goalies drafted around pick 65 to 90, where the board's late goalies
average 185 against his 271. Requiring a clear starter last season for any goalie the board takes
(with the limit enforced) improves rounds 11-22 by +0.8 to +4.5 points a pick and cuts goalies a team
to about 3.3, but leaves most of the gap.

**Depth forwards beat depth defensemen (explanation 3 is supported, and it is not enough).** Players
past a team's starters (10 forwards counting the utility slot, 5 defensemen, 2 goalies), by points: a
bench forward averaged 137 to 148, a bench defenseman 99, a bench goalie 153 to 218. Bench
defensemen are rare (0.74 a team in the room, none for the maintainer). The board's late picks
include 41 defensemen against his 30, and its late forwards score 171 against his 205. Capping the
board's defensemen at the starting count helps his team by +2.4 points a pick but costs the room's
teams -0.7, so it is not enough alone.

**Much of the late gap is the replay itself (the maintainer's fourth explanation).** In the
one-team-at-a-time replay every other team keeps its real picks. When our strategy takes a player
another team really drafted later, that team's pick is gone and it takes the earliest-drafted player
still left. That cascades, and in later rounds it need not be what the team would do. The maintainer's
real picks have no such displacement, so they are scored on a cleaner draft than ours. Under today's rule
6.5 opponent picks a replay in rounds 11-22 (7% of them) and 5.8 in rounds 1-10 are replaced this way.
Changing only the rule for a displaced pick, for the maintainer's team (points per pick, rounds 11-22):

| Others in the room | Real picks | Our board | Gap |
|---|---|---|---|
| Real picks; a displaced team takes the earliest drafted (today) | 201 | 168 | -33 |
| Real picks; a displaced team takes our board's best for need | 201 | 185 | -16 |
| Real picks; a displaced team takes the best projection | 201 | 186 | -15 |
| Every other team uses our board (same room for both) | 184 | 182 | -2 |
| Every other team takes the best projection (same room for both) | 179 | 187 | +8 |

In the same room for both strategies the late-round deficit nearly disappears, and our board leads in
rounds 1-10 by 19 and 8 points a pick in those two rooms. Across every team in the leagues the picture
is the same, with a gap of -23 today, -5 to -7 when displaced teams re-pick by board or projection,
and +5 to +14 in the same-room runs. So most of the 33 points is the yardstick, not bad late picks:
the real picks are scored with no displacement, and ours with it.

**What is unexplained.** After the replay rule, the roster cap and the role and depth tests, 15 or so
points of the maintainer's gap remain in the least favorable replay and about none in the same-room
ones. What is left may be knowledge the board lacks (news, prospects, call-ups), which the backtest
cannot test, or the yardstick: points per late pick counts every pick, but only the points of a
team's best lineup count, so a bench player's season mostly doesn't.

## Decision

Proposed, for the maintainer to approve before any code:

1. **Enforce position limits in the backtest and pick suggestions. Done:** PR 53, with PR 54 for
   ESPN's bench and flex entries (approved by the maintainer in the thread). `Backtest` takes
   `position_limits:` (from the league's settings, as `ValueBoard` does) and every non-real strategy,
   the fallbacks and `pick_views`' `best_by_slot` skip a player whose position is at its limit on that
   team's roster, keepers included. Strategies added later (PR 47's tiers, PR 48's custom ones) must
   apply the same check. The numbers above already include it.
2. **Value a goalie by role, not by his points alone.** Expected points get weighted by last season's
   role: a clear starter at full value, a shared goalie at the shared role's share of games, a backup
   at the backup's, from the role's games share ([ADR 0045](0045-shrink-predictions-per-position.md)
   already calibrates goalies by role). Past the goalie starting slots a goalie is bench insurance: he
   is taken only if he was a clear starter last season, never beyond the roster limit, and the board
   stops at 3 unless a clear starter is still there late.
3. **Draft the maintainer's shape.** Fill the goalie slots first, up to the limit only for clear
   starters; take the defensemen the starting slots need and no more; every utility and bench spot is
   a forward unless a defenseman's expected points beat every forward still on the board.
   Today's board does not do this on purpose: its bench pass counts bench slots for any position up to
   its cap, and the backtest's `:ours` fills open starting slots then takes the best value of anyone,
   so it drafted 5.3 defensemen a team to the maintainer's 5.0 (about 0.3 on the bench).
4. **Value the bench by position, from the league's rules.** A bench slot's value is the expected
   points of the best depth player at that position above replacement, computed from the scoring
   rules and the season's data, not a fixed rule that forwards win. Under this league's current
   settings that favors forwards; if the rules change, the valuation follows. Bench caps by position
   come from the limits (item 1) and, for defensemen, from the number of bench slots rather than a
   cap multiple.
5. **Judge the change by lineup points, not points per pick.** The backtest also reports each team's
   best lineup from its picks under the league's slots, so a bench player counts only as much as he
   fills in.
6. **Compare in the same room and say what a displaced team does.** The backtest's headline
   comparison puts both strategies in the same room (every other team using the same rule) and reports
   the real-picks room beside it with the displaced-pick rule named, with the displaced team taking
   its own board's best player left, not the earliest drafted, as the default. The 33-point late gap above is
   from the rule the backtest has today and should not be quoted without that.
7. **Acceptance.** On the same 10 league-seasons, with the weights fitted on some seasons and checked
   on the others as ADR 0045 does: no loss in rounds 1-10, and a narrower rounds 11-22 gap, and a higher
   lineup total than today's board. If the held-out check fails, items 2 to 4 are not kept; items 1
   and 6 stand regardless. The late-round gap is judged in the same room, since that is where it
   largely vanishes today; the targets are no loss in rounds 1-10 and a higher lineup total.

## Alternatives considered

- **Do nothing but the limit fix.** The limit fix removes the goalie excess and moves the late gap
  by 1.6 points a pick, so it is not the cause of the gap. The replay rule (item 6) is the larger
  part of it.
- **A hard rule: at most 3 goalies, or no bench defensemen.** Simple, but the numbers above show it
  helping one team and hurting the others, and it breaks if the maintainer's settings change.
- **Copy the maintainer's pick order for rounds 11-22.** Fits the past and teaches nothing for a
  different room or league.
- **Count on a backup goalie for injury upside.** The data above values backups at 78 points; the
  maintainer also said not to rely on it.

## Consequences

- The backtest's reported numbers moved when item 1 landed (4.8 goalies a team became 3.6); PR 47's and
  PR 48's findings predate it and need a re-run after they rebase on main.
- Items 2 to 4 are board changes and need a held-out check before they ship; this ADR changes no code.
- Tickets for the other items come once the maintainer approves.
