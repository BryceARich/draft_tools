# 0051. Value bench players and goalies by role, and enforce roster limits in the backtest

- **Status:** Accepted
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
| Our board, for slots still needed, today (PR 53, 54, 55) | 268 | 185 |
| Our board, as first measured (no limits; a displaced team takes the earliest drafted) | 277 | 167 |

The first measurement drove this ADR; PRs 53, 54 and 55, which came out of it, took most of the late
gap away, and the numbers below are re-run on today's backtest unless a row says otherwise.

As first measured, in rounds 19 and later the board took a goalie 53% of the time (the maintainer 8%)
and drafted 4.8 goalies a team (the maintainer 4.0); today it is 25% and 3.8. The league's limit is
4 goalies a roster. Only aggregates over
the 10 league-seasons are shown here; no league or player data is in this ADR. Calibration
([ADR 0045](0045-shrink-predictions-per-position.md)) and tiers (ADR 0026 in
PR 47, not yet beating the board) are context; this ADR changes neither.

The maintainer's drafting shape: as many goalies as the limit allows, the fewest defensemen the
starting slots need, and every utility and bench spot a forward unless a defenseman outperforms all
the remaining forwards.

In hockey leagues position limits are active nightly, so outside a handful of days a year most
skaters can start on their game days; a bench forward or defenseman is rarely dead weight. Goalies
are the exception: they compete for the goalie slots, so the ideal is four true starters or tandem
goalies, where no goalie sits as a backup.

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
count as unlimited positions. The first two rows are with both fixes and the old displaced-pick rule; the third is today's backtest:

| | Goalies a team | Goalie share, round 19+ | Rounds 11-22, points per pick |
|---|---|---|---|
| Before PR 53 | 4.8 | 53% | 167 |
| With the limit enforced (PR 53, 54) | 3.6 | 23% | 168 |
| And displaced teams re-pick by our board (PR 55), today | 3.8 | 25% | 185 |

(A *keeper* here is a pick ESPN flags `keeper` in a draft: a player kept from last season, placed on
his team before the draft. None of the maintainer's leagues has one in any of the seasons tested, so
keepers changed none of these numbers; the limit code counts them for leagues that do.)

So the cap explains the excess goalies, but only about a twentieth of the late-round gap: the real
deficit was not goalie overdrafting.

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
average 223 for his team (186 across the other teams) against his 271. Requiring a clear starter last
season for any goalie the board takes improves rounds 11-22 by +2.1 points a pick for his team and
+2.8 for the others, and cuts goalies a team to 3.2, which closes only a little of the gap.

**Depth forwards beat depth defensemen (explanation 3 is supported, and it is not enough).** Players
past a team's starters (10 forwards counting the utility slot, 5 defensemen, 2 goalies), by points: a
bench forward averaged 137 to 148, a bench defenseman 99, a bench goalie 153 to 218. Bench
defensemen are rare (0.74 a team in the room, none for the maintainer). The board's late picks
include 40 defensemen against his 30, and its late forwards score 195 against his 205. Capping the
board's defensemen at the starting count does not help: -0.8 points a pick for his team and -0.7 for
the others, so a hard no-bench-defensemen rule is not supported by the backtest, though his
preference for forwards is.

**Much of the late gap was the replay itself (the maintainer's fourth explanation).** In the
one-team-at-a-time replay every other team keeps its real picks. When our strategy takes a player
another team really drafted later, that team's pick is gone and it used to take the earliest-drafted
player still left. That cascaded, and in later rounds it need not be what the team would do. The
maintainer's real picks have no such displacement, so they were scored on a cleaner draft than ours.
Under the old rule 6.5 opponent picks a replay in rounds 11-22 (7% of them) and 5.8 in rounds 1-10 were
replaced this way; under today's rule it is 13.1 (15%) and 9.9, since displaced teams now take players
others want. Rounds 11-22, points per pick, for the maintainer's team:

| Others in the room | Real picks | Our board | Gap |
|---|---|---|---|
| Real picks; a displaced team takes the earliest drafted (the old rule) | 201 | 168 | -33 |
| Real picks; a displaced team takes our board's best for need (today's default) | 201 | 185 | -16 |
| Real picks; a displaced team takes the best projection | 201 | 186 | -15 |
| Every other team uses our board (same room for both) | 177 | 182 | +5 |
| Every other team takes the best projection (same room for both) | 182 | 187 | +4 |

In the same room for both strategies the late-round deficit is gone, and our board leads in rounds
1-10 by 18 and 8 points a pick in those two rooms. Across every team in the leagues: -23 under the
old rule, -5 and -7 today and with a projection re-pick, and +8 and +11 in the same-room runs. So most
of the original 33 points was the yardstick, not bad late picks.

**What the late-round picks have in common.** Over rounds 11-22, picks of the board and of the
maintainer differ in these ways (aggregates, 10 league-seasons):

- **Net total.** Per team-season, summing every pick's points, the maintainer's draft is 132 points
  ahead (2.6%) in the real room, all of it from the 10-team league (+297; the 5-6 team league goes to
  the board by 34). On best lineup under the league's slots the board leads by 49 for his team and by
  130 across all teams, and the 10-team league is a tie. In the same room the board leads both ways,
  by 238 (216 on lineup) for his team and 187 (137) across all teams.
- **Over-pricing.** The board's late picks are projected higher than his (193 against 183 points for
  his team) and score lower (185 against 201): they land 8 below projection, his 18 above (-14 and +14
  across all teams). Taking the highest value each time picks out the projections that are too high,
  which is why the board's late picks were drafted earlier by the room (average real pick 107 against 122).
- **Players coming off a shortened season.** He takes them twice as often (21% of late picks across
  teams, 10% for the board) and they beat projection by about 25 points, so the blend underrates a
  rebound, the gap ADR 0041's expected-games setting is for.
- **Position.** The board takes fewer late forwards (50% against 58%) and more goalies (18% against
  10%); its late forwards score 180 against 194 and its goalies 191 against 206, while its late
  defensemen do better (154 against 141).
- **Players with no history.** About 2% of the board's late picks had no NHL games in the three prior
  seasons and scored almost nothing, about 3 points a pick; his 1% scored 98.
- **A new team.** Players who changed team since the prior season are 17% to 18% of late picks on
  both sides. Across the top 300 by projection of every season they land about 10 points under
  projection, against 15 over for those who stayed, so the blend, which ignores the move, overrates
  them. The board's late picks on a new team land 6.6 under projection (his team's 6.4), the maintainer's
  8.9 over for his team and 0.1 over across teams. It explains about 1 of the roughly 12 points of
  projection gap across all teams and about 3 of the 10 for his team: small, but a team change is a
  real, systematic discount, and his picks beat it more than ours do on a small number of picks.
- Age could not be tested; the player data here has none.

**Playing each other team (the maintainer's request).** For every team in every season (76
team-seasons) the board replays that team's draft in place of its owner, the others as drafted:

| | Every team | The maintainer's team | The other teams |
|---|---|---|---|
| Lineup, real picks / our board | 3990 / 4120 | 4153 / 4202 | 3966 / 4108 |
| All picks, real picks / our board | 4690 / 4768 | 5033 / 4901 | 4638 / 4748 |
| Teams our board beats, by lineup / by all picks | 58% / 49% | 50% / 20% | 59% / 53% |
| Same room for both: teams our board beats by lineup | 70% | 90% | 67% |

So against the other owners the board is ahead by about 130 lineup points (3%) and wins on 59% of
them; the maintainer's team is the strongest it meets on all picks (it wins 20% of the time) and a
tie on lineup. What this shows about distortions:

- **The edge is in the middle and late picks.** By draft position (thirds) the board's lineup gap is
  -0.3 for the first third, +212 for the middle and +153 for the last. First pickers take the best
  players either way, so only the later teams have anything to gain.
- **Displaced picks barely drive the result.** About 23 opponent picks are displaced a replay and
  the correlation between that count and the board's lineup gap is 0.19.
- **Both leagues agree.** The 5-6 team league's gap is +131 lineup points and the 10-team league's +130,
  so the result is not one league's.
- **The board's edge is a lineup edge, not a pick-total edge.** It wins by lineup 58% of the time but
  by all picks only 49%, which fits its depth picks scoring less (over-pricing, above).
  Per item 5, the lineup is a diagnostic for hockey; the pick total is the measure.

**A positional standard for a displaced team (the maintainer's idea).** A human who wanted a goalie
this turn still takes a goalie when theirs is gone. Modelled as: a team whose real pick was taken
takes our board's best player of the same kind (goalie, defenseman or forward) it was after. Compared
with taking our board's best for a needed slot, in the real room:

| | Lineup | All picks | Late points a pick | Teams beaten by lineup |
|---|---|---|---|---|
| Real picks | 3990 | 4690 | 177.9 | |
| Board, displaced team takes best for need (today) | 4120 | 4768 | 173.1 | 58% |
| Board, displaced team takes the same kind of player | 4161 | 4791 | 174.0 | 76% |

It adds about 40 lineup points (1%) and lifts the share of teams the board beats from 58% to 76%, but
narrows the late-points gap by under 1 point a pick (for the maintainer's team 184.7 to 185.7), so
it is a refinement of the opponents' behavior, not the answer to the late gap.

**What is unexplained.** After the replay rule, the roster cap and the role and depth tests, about 16
points of the maintainer's gap remain in the real-picks room (5 across all teams) and none in the
same-room ones. What is left may be knowledge the board lacks (news, prospects, call-ups), which the
backtest cannot test, or the yardstick: points per late pick counts every pick, but only the points
of a team's best lineup count, so a bench player's season mostly doesn't.

## Late-round gap re-check (2026-12-22)

After the position limits, the board replay rule and the drafting shape, where does our board still trail the real picks? Real-picks room, drafting shape on, 76 team-seasons, average points a pick (aggregates only). "Real picks" are every team's real picks, not only the maintainer's; the maintainer's own team is in the second table.

| Rounds | Real picks, all teams | Our picks | Difference | Real picks' projection | Our picks' projection |
|---|---|---|---|---|---|
| 1-5 | 287.0 | 301.4 | +14.4 | 266.6 | 279.6 |
| 6-10 | 223.9 | 242.0 | +18.1 | 205.6 | 226.5 |
| 11-16 | 193.8 | 173.2 | -20.5 | 176.1 | 186.6 |
| 17-22 | 162.1 | 175.1 | +13.0 | 152.2 | 191.3 |

The maintainer's own team (10 team-seasons across the two leagues, so small numbers; same room):

| Rounds | Real picks, own team | Our picks | Difference | Under 20 points, real | Under 20 points, ours |
|---|---|---|---|---|---|
| 11-16 | 219.9 | 187.2 | -32.7 | 0% | 7% |
| 17-22 | 181.7 | 191.1 | +9.4 | 0% | 10% |

The own team shows the same shape as all teams: behind in rounds 11-16, ahead in 17-22, and a tail of late picks that score under 20 points which the real picks almost never have.

- **The gap is left in rounds 11-16 only**, about -4 points a pick over rounds 11-22 (178 against 174), and mainly in 2025-26 (166.4 against 157.0, 31 team-seasons); in 2022-24 rounds 11-22 are level (185.9 against 186.0).
- **A likely explanation is busts, not position.** Rounds 11-22 position shares are close (forwards 58% and 55%, defensemen 33% and 30%, goalies 10% and 15%). But 10% of our late picks score under 20 points against 2% of the real picks (forwards 14% against 2%, goalies 15% against 5%, defensemen none). Those players were projected near 199 points, so the board believed in them. Leaving them out lifts our late picks to 193.8 a pick against the real picks' 181.0 (+13), but that cut picks on the result: it removes 10% of our picks and 2% of theirs, so it favors our board and is not a test. It shows where the gap sits, not what causes it.
- **Why it matters:** the projections include players who then barely played (injured, sent down, left the league). The maintainer sees that news at the draft; the board does not.

### Is the late gap just the price of our early lead?

The maintainer's question: do we overperform so much early that later rounds are bound to look worse against the real draft? Tested by copying the real picks for the first rounds and using our board only after, for each team-season (76, drafting shape on, hockey pick total, one team changed at a time). Reproduce with `script/late_gap_matched.rb` (your own leagues, ESPN cookies; `ROOM=real` or `ROOM=same`, and `OUT=` a folder outside the repo). From round 11 our board takes over a roster built by the real picks with the goalies-first shape applied, which may itself cost some of the points in rounds 11-16.

**Answer: in the real room, pooled, copying the early picks did not close the gap, and the pooled gap comes from 2025-26 (31 team-seasons). In 2022-24 it is not there. In the same room it is not there at all, so the cause is open.**

Real room (the other teams draft as they did), average points a team-season, difference from the real picks. "Matched" copies the real picks through round 10, then uses our board:

| Period | Measure | Real picks | Our board | Matched to round 10 |
|---|---|---|---|---|
| All 76 | Total | 4690 | 4807 | 4634 |
| All 76 | Rounds 1-10 | 2555 | 2717 | 2555 |
| All 76 | Rounds 11-22 | 2135 | 2090 | 2080 |
| All 76 | Picks under 20 points, rounds 11-22 | 0.21 | 1.22 | 1.33 |
| 2022-24 (45) | Rounds 11-22 | 2231 | 2233 | 2243 |
| 2022-24 (45) | Picks under 20 points, rounds 11-22 | 0.22 | 1.07 | 1.22 |
| 2025-26 (31) | Rounds 11-22 | 1996 | 1883 | 1843 |
| 2025-26 (31) | Picks under 20 points, rounds 11-22 | 0.19 | 1.45 | 1.48 |

Same room (every other team drafts by our board; "real picks" means that team keeps its real picks):

| Period | Measure | Real picks | Our board | Matched to round 10 |
|---|---|---|---|---|
| All 76 | Total | 4633 | 4671 | 4714 |
| All 76 | Rounds 11-22 | 2039 | 2107 | 2120 |
| 2022-24 (45) | Rounds 11-22 | 2163 | 2205 | 2265 |
| 2025-26 (31) | Rounds 11-22 | 1858 | 1964 | 1910 |

- **Part of the early lead is given back.** In the real room our board leads by 163 after round 10 and ends 117 ahead, about 46 points given back in rounds 11-22 (rounds 11-16 give back 123, rounds 17-22 win back 78).
- **Matching the early picks did not close the gap in the real room:** rounds 11-22 stay 56 below the real picks pooled (2080 against 2135), so spending the good late players early is not what produces it. But the pooled number is all 2025-26 (-153 there, +12 in 2022-24).
- **The bust tail does not depend on the early picks.** Our board has about 1.2 to 1.3 picks a team under 20 points in rounds 11-22 against 0.2 for the real picks, with or without the early picks matched, and in both periods. The shortfall in rounds 11-22 is in 2025-26 only; whether busts cause it is not proven (the bust tail is there in both periods).
- **In the same room there is no late gap**: our board is ahead in rounds 11-22 in both periods (+68 pooled, +81 matched). So the real-room shortfall depends on what the real teams leave for us, which this test cannot explain.
- **Not settled:** the cause. Early-round spending is unlikely (matching did not help); the bust tail is a candidate but is also present in the period with no shortfall. One period carries the result, and 31 team-seasons is a small sample.

**Next step (not a decision):** the next lever is availability at draft time, not value. A ticket to test it would use ESPN's injury status and games played the season before to drop or discount a player the board cannot expect to play, and measure it by the share of late picks under 20 points and the late points a pick. Filed as #74, ready since the maintainer approved it. Nothing is built here.

## Decision

Approved by the maintainer in the thread, built as the separate tickets listed under each item:

1. **Enforce position limits in the backtest and pick suggestions. Done:** PR 53, with PR 54 for
   ESPN's bench and flex entries (approved by the maintainer in the thread). `Backtest` takes
   `position_limits:` (from the league's settings, as `ValueBoard` does) and every non-real strategy,
   the fallbacks and `pick_views`' `best_by_slot` skip a player whose position is at its limit on that
   team's roster, keepers included. Strategies added later (PR 47's tiers, PR 48's custom ones) must
   apply the same check. The numbers above already include it.
2. **Value a goalie by role, not by his points alone, with role from last season's status and news
   where we have it** (#60). Expected points get weighted by role: a clear starter at full value, a shared
   goalie at the shared role's share of games, a backup at the backup's. The role is last season's games
   share ([ADR 0005](0005-value-over-replacement.md), [ADR 0045](0045-shrink-predictions-per-position.md))
   adjusted by what we know now: the maintainer's expected-games setting
   ([ADR 0041](0041-expected-games-override.md)) holds his news (injured, traded, a new tandem), and a
   goalie whose team changed is flagged uncertain. News the data cannot supply stays with that setting;
   the board does not guess it. The target is four true starters or tandem goalies: past the goalie
   starting slots a goalie is bench insurance, taken only if he was a clear starter last season, never
   beyond the roster limit.
3. **Draft the maintainer's shape** (#61, with item 4). Fill the goalie slots first, up to the limit only for clear
   starters; take the defensemen the starting slots need and no more; every utility and bench spot is
   a forward unless a defenseman's expected points beat every forward still on the board.
   Today's board does not do this on purpose: its bench pass counts bench slots for any position up to
   its cap, and the backtest's `:ours` fills open starting slots then takes the best value of anyone,
   so it drafts 5.2 defensemen a team to the maintainer's 5.0 (about 0.2 on the bench).
4. **Value the bench by position, from the league's rules.** Because limits are active nightly, a
   bench skater's value is the game days he starts, not a lineup slot all season. A bench slot's value is the expected
   points of the best depth player at that position above replacement, computed from the scoring
   rules and the season's data, not a fixed rule that forwards win. Under this league's current
   settings that favors forwards; if the rules change, the valuation follows. Bench caps by position
   come from the limits (item 1) and, for defensemen, from the number of bench slots rather than a
   cap multiple.
5. **Judge hockey changes on the pick total; use the best lineup for football** (#57). The backtest can
   also score each team's best lineup from its picks under the league's slots (PR 62), so a bench player
   counts only as much as he fills in. The maintainer decided this applies to football, where lineups are
   set weekly and players collide for the same slots, and carries little or no weight in hockey: lineups
   are set nightly, on about 90% of nights every rostered player who plays can start, and a season-long
   lineup undercounts depth and credits only two goalies, so it undercounts the four-starter goalie plan
   the maintainer wants. The backtest page shows the lineup column for football only. Hockey changes are
   judged on the pick total, with the position limits (item 1) guarding the mix, so a roster cannot
   win by piling up one position. The lineup stays available as a diagnostic for hockey.
6. **Compare in the same room and say what a displaced team does. Done:** PR 55. A displaced team
   takes its own board's best player left, not the earliest drafted, by default (`displaced:` keeps
   the old rule for comparison), and the backtest page shows the real picks and our board in the same
   room, every other team using our board. The 33-point late gap first measured came from the old rule
   and should not be quoted without that.
7. **Acceptance.** On the same 10 league-seasons, with the weights fitted on some seasons and checked
   on the others as ADR 0045 does: no loss in rounds 1-10 or in the same-room rounds 11-22, and a higher
   pick total than today's board. If the held-out check fails, items 2 to 4 are not kept; items 1
   and 6 stand regardless. The late-round gap is judged in the same room, since that is where it
   is already closed today, so the real test is the pick total. For football the same test uses the
   best lineup (item 5).

8. **Keep a positional-standard rule for a displaced team as a comparison.** `displaced: :position` takes
   the board's best player of the kind the team was after (goalie, defenseman or forward). It stays
   off by default: it lifts the pick total about 0.4% (0.6% with `displaced: :projection`) and the share of teams the board
   beats by lineup from 60% to 70%, and moves the late gap by under 3 points a pick. Built with item 6's code,
   next to it (#59, PR 63): it is a filter (`same_kind:`) that combines with each ranking
   (`:board`, `:projection`, `:earliest`), not a rival rule, and helps with all three. The best
   combination so far is same kind with `:projection`: 4791 pick total, against 4768 today.
9. **Report the board against every team, not only the maintainer's** (#58). The backtest page shows the
   per-team comparison on the pick total (which teams the board beats, by draft position; the lineup
   too for football), since the maintainer's
   team is its hardest case and not the typical one.
10. **Football follow-up, not built: weekly bench value with bye weeks.** For football the best lineup
   should value a bench player by the weeks he replaces a starter, and bye weeks are known in advance,
   so which starter a bench player replaces, and in which week, can be predicted. This is a weekly
   lineup model and applies to football only; hockey does not need it. It needs its own ticket
   when football work starts (not filed now).
11. **Not decided here:** modelling a team change, line placement and recent team trends. The team-change
   finding above is small for the late gap but systematic; it is proposed as its own ticket,
   [#56](https://github.com/BryceARich/draft_tools/issues/56).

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

- The backtest's reported numbers moved when items 1 and 6 landed (4.8 goalies a team became 3.8, and
  the late gap 33 points a pick became 16); PR 47's and PR 48's findings predate them and need a re-run
  after they rebase on main.
- Items 2 to 4 are board changes and need a held-out check before they ship; this ADR changes no code.
- Tickets for the other items come once the maintainer approves.
