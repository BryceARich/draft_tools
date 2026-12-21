# 0045. Shrink the board's predictions per position

- **Status:** Accepted
- **Date:** 2026-12-21
- **Issue:** #45

## Context

The backtest ([ADR 0024](0024-backtest-simulation.md)) on two real leagues over three seasons
(about 6,000 player-seasons, each scored under its own season's rules) found the board predicts too
high, most of all for goalies. For the 250 best-predicted players a season:

| Position | Correlation with actual | Predicted minus actual | Typical miss |
|---|---|---|---|
| Forwards | 0.75 | 16 | 44 |
| Defense | 0.58 | 19 | 39 |
| Goalies | 0.61 | 45 | 74 |

Value over replacement ([ADR 0005](0005-value-over-replacement.md)) treats a predicted point the same
at every position, so overshooting goalies and defense sends them up the board too early.

Findings the decision rests on:

- **Actual points follow predicted points with a slope under 1**, stable across seasons: forwards
  about 0.92, defense 0.81, goalies 0.79 (intercepts +1, +16, +8).
- **The gap is mostly missed time.** Among players who played at least 80% of a full season the
  mean miss is -5 (F), -1 (D), -9 (G). Among those who didn't it is -70, -62 and -84. The share who
  missed time is 14%, 18% and 41%.
- **The blend weights are fine.** Alone, last season and ESPN's projection are the strongest
  predictors (r 0.64 to 0.81); the season three back adds nothing when the others are present, and
  goalie history past one year is nearly worthless. A fit per position did not beat the default
  50/30/15/5 on a held-out season, whereas the default with one slope and intercept per position
  did on error for D and G and tied for F.

## Decision

- **Calibrate each position's blended points** as `calibrated = intercept + slope * blended`,
  before value over replacement is computed. Defaults come from the fit above and are constants in
  `ValueBoard` like the other placeholders, overridable per call.
- **The blend weights stay as they are.**
- **Check on a season held out:** fit on two seasons, test on the third, and report error and
  correlation for the calibrated and uncalibrated board. The constants are only kept if the
  calibrated board wins on the held-out season.
- **The backtest reports two totals:** all players, and with players who missed time (under 80% of a
  full season) set aside, since missed time is not predictable and should not hide how well the
  board ranks healthy players.
- The board shows the calibrated points and keeps the raw blend beside it.
- **Goalies are calibrated by role, not only by position.** Whether a goalie starts decides his
  games, and that depends on health and on his team's tandem (C2-04's starter, shared and backup
  roles, [ADR 0005](0005-value-over-replacement.md)). A goalie traded to a team with a weaker or
  stronger partner can gain or lose games, which his past seasons can't show. So the goalie
  calibration is fitted per role the goalie held last season, and a goalie whose team changed
  since is flagged as uncertain, not given a role-based confidence. If the held-out check shows
  roles don't improve on one goalie slope, the ADR falls back to a single goalie calibration.

## Alternatives considered

- **Re-fit the blend weights per position.** Did not beat the defaults on held-out data.
- **A separate injury-risk discount per player.** Better in principle, but nothing in the data
  predicts who gets hurt; the position-level average already captures the expected cost.
- **Shrink only goalies.** Defense is nearly as biased, and forwards slightly; one rule is simpler.

## Consequences

- Goalies and defense move down the board, so the board stops over-drafting them.
- The constants come from two leagues' worth of data: they should be re-fitted as more seasons
  and leagues are available, and the backtest is the check.
- Scoring rules differ between leagues, so the fit is on rescored points but the constants are
  not league-specific; re-fitting per league is left for later.

## Result (held-out season, 2026-12-21)

Fit on two seasons, tested on the third, top 300 forwards, 150 defensemen and 60 goalies a league-season:

| Position | Mean miss, raw to calibrated | Typical miss, raw to calibrated |
|---|---|---|
| Forwards | +12.6 to +0.6 | 40.7 to 40.1 |
| Defense | +11.0 to +0.1 | 30.7 to 29.2 |
| Goalies | +23.7 to +2.6 | 70.9 to 65.7 |

Constants kept (calibrated = intercept + slope x blended): forwards -1.2 and 0.93, defense +5.1 and
0.86, goalies +33.8 and 0.70. Calibration by last season's role did **not** beat one goalie line
(typical miss 66.9 against 65.7), so the single goalie calibration stays. Healthy players are
under-predicted by design (an expected-injury discount), so the backtest shows totals both ways.

On the two real leagues the replayed board's league total moved from 37,326 to 40,291 in one and from
18,510 to 18,320 in the other, against 44,453 and 18,561 for the actual picks. The constants were fitted on
these seasons, so this is not independent evidence, and the board still does not beat the actual
picks. What else drives that gap is the next thing to look at.
