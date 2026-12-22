# 0026. Suggest picks by the cost of waiting at each position

- **Status:** Proposed
- **Date:** 2026-12-21
- **Issue:** #26

## Context

Value over replacement ([ADR 0005](0005-value-over-replacement.md)) scores a player against a fixed
replacement level. The backtest ([ADR 0024](0024-backtest-simulation.md)) shows a replay that takes
the best value for each needed slot still trails the maintainer's own picks on two real leagues. The
maintainer drafts by **tiers**: when a few players at a position score far above the rest, a
manager either gets one of them or makes the ground up by taking the biggest remaining drop-off
somewhere else. What matters is how steep the drop is after the player, and how many of that
position the teams around you will take before your next turn (a run). This matters more in
football, but applies to hockey too.

## Decision (proposed)

Draft the whole roster into the **highest tiers available at each position**, with points over
replacement ([ADR 0005](0005-value-over-replacement.md), calibrated by
[ADR 0045](0045-shrink-predictions-per-position.md)) deciding who is in which tier. The suggestion
looks both ways.

**Tiers.** At each position, sort the available players by value over replacement and start a new
tier where the gap to the next player is large: at least `k` times the median gap among that
position's top players (`k` is a placeholder the backtest tunes). Tier 1 is the top.

**Looking forward: the cost of waiting.** For a team picking now:
- `m` is picks until its next turn, from the draft order.
- `E` is the expected number taken at the position before then: `m` times its recent share (the last
  N picks, N = teams) blended with its share of open roster demand, so a run shows up in `E`.
- `cost_wait = a1 - a(1+E)`, with `a1 >= a2 >= ...` the available players' values. A tier about to be
  drained, or a thin position on a run, has a high cost.

**Looking back: what a missed drop-off costs.** If a position's top tier is already gone, the
position's remaining list is a plateau (low `cost_wait`) or a thin one (high). The team has two options, and the
suggestion compares them in points:
- **Cut losses at the position:** take the best of the tier that is left now, if it is thin and
  draining (the thin case is what `cost_wait` already flags).
- **Make the ground up elsewhere:** take the best player of a tier elsewhere that is about to be
  drained, accepting the shortfall at the missed position because the plateau there lets it wait.

**The comparison.** Each candidate pick gets a one-step lookahead score: the team's expected roster
points if it takes that player now and then fills each open slot with the best player the expected
takes `E` leave at its next turn. Pick the highest. This is the same cost-of-waiting number summed
over the roster, so it weighs "get ahead of a drop-off here" against "lose a little at the position I
fell behind on". The page shows each position's tier of its best available player, the tiers left,
and the `cost_wait`, so the reason for the suggestion is visible.

**How it's built and tested.** Tiers is a **ranking**, not a separate strategy, so it combines with every
filter we already have. Position limits, `same_kind` and the drafting shape ([ADR 0051](0051-bench-and-goalie-valuation.md))
decide who may be taken; the ranking decides who is best among them. Two options, both off by default:
`Backtest.new(ranking: :tiers)` for our own picks and `displaced: :tiers` for a team whose real pick was
taken. This version is the cost-of-waiting ranking only; the tier cut (the gap rule with `k`) is not built.
It stays only if it beats the value ranking on the held-out seasons.

## Results

Rebuilt on the current `main` (position limits, the board replay rule), on the maintainer's leagues, per
team-season, aggregates only. Hockey: 76 team-seasons (2022-24 and 2025-26 separately below). Football: 58.

Hockey, our board's pick total:

| Ranking | Real room | Same room | 2022-24 real room | 2025-26 real room |
|---|---|---|---|---|
| Before: value (today) | 4768.0 | 4670.2 | 5176.4 | 4175.3 |
| After: `ranking: :tiers` | 4600.4 | 4404.5 | 4984.8 | 4042.5 |
| After: shape rules plus tiers | 4450.7 | 4350.3 | 4885.6 | 3819.5 |
| After: `displaced: :tiers` | 4819.4 | 4670.2 | 5223.1 | 4233.3 |
| After: `displaced: :tiers` plus same kind | 4838.7 | 4670.2 | 5248.3 | 4244.1 |

Football, our board's pick total and best lineup (the football measure):

| Ranking | Pick total, real room | Best lineup, real room | Best lineup, same room |
|---|---|---|---|
| Before: value (today) | 2541 | 1650 | 1715 |
| After: `ranking: :tiers` | 2314 | 1720 | 1683 |
| After: `displaced: :tiers` | 2514 | 1584 | 1715 |
| After: `displaced: :tiers` plus same kind | 2526 | 1627 | 1715 |

- **Hockey, our own picks: not kept.** Tiers loses 168 points (3.5%) in the real room and 266 in the same
  room, and it loses in both periods. Combined with the drafting shape it loses more.
- **Football, our own picks: promising, not decided.** The pick total falls 9%, but the best lineup rises
  70 points in the real room (+4.3%), in both periods (+96 on 2022-24, +34 on 2025-26), closing most of the
  lineup gap to the real picks (1720 against 1757). In the same room it is 32 lower. Football lineups are
  the measure that matters, so it stays an option to test further, with bye weeks.
- **`displaced: :tiers` is a replay choice, not a better board.** In hockey it raises our total (+51, +71
  with same kind, in both periods) because the other teams then take cost-of-waiting players and leave the
  ones our board wants. That says nothing about how real people choose; it would need checking against the
  real drafts. In football it lowers the lineup. It is left off.

## Status of the option

Tiers is **opt-in and football-leaning**. It is off unless chosen (`ranking: :tiers`, `displaced: :tiers`); with it off,
no existing number changes. Nothing in the app switches it on yet. On the maintainer's leagues it helps football
(best lineup +4.3% in both periods, pick total -9%) and hurts hockey (pick total 4768 to 4600), so the maintainer
asked (2026-12-22) to keep it as an opt-in option and to document it as helping football and hurting hockey. This
ADR is still Proposed until he accepts it. Nothing in the code stops the option being used for hockey; the docs say
not to. Known limitation: the ranking takes the position with the largest drop-off whatever its level, so it can
reach for a thin, low-value position; a floor or a roster-points comparison is the next refinement.

**What shipped.** The Decision above describes the full design (tier cut with `k`, one-step lookahead over the whole
roster, cut-losses against make-ground-up). Only the per-position cost of waiting is built, as a ranking; the
rest is not built.

## Alternatives considered

- **Keep value over replacement only.** Already trails the maintainer's picks.
- **Look ahead by simulating the other teams' picks many times.** Closer to the real thing, but
  slow to build and to explain; the expected-takes version is the same idea with a point estimate.
  A later step if the simple one shows promise.
- **Fixed tier cutoffs (such as top 12 at a position).** Throws away league size and roster rules.

## Consequences

- Suggestions depend on the draft's actual recent picks, so they need the live draft (C2-06) as
  well as the backtest; the backtest supplies them from the real draft.
- Football has more positions and flex slots; the same formula applies, and football tuning is
  left for C2-13.
- The constants (`k` per position, N, the blend of recent and open-demand shares) are placeholders until the
  backtest tunes them; with only two leagues, they must be checked on a held-out season.
