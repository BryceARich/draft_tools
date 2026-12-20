# 0022. Show the 2025-26 draft review as picks in draft order, scored under that season's rules

- **Status:** Proposed
- **Date:** 2026-12-20
- **Issue:** #22

## Context

C2-11 adds the first page under a selected league (ADR 0020's `r.on "leagues", ...` tree): a review
of a hockey league's 2025-26 draft. For every pick it shows who was taken, by whom, and how that
player's 2025-26 season actually went. The backtest (C2-12) builds on it by adding the board's best
available at each pick, so the shape chosen here is the one C2-12 extends.

What the inputs give us (checked on `sports_ingest` `main` after M4-12, #137):

- **Picks:** `ESPN::Read::Drafts#history(league_id, season: 2026)` returns a `Draft` with `drafted`,
  `in_progress` and `picks`, each a `DraftPick` of `overall_pick`, `round`, `round_pick`, `team_id`,
  `player_id` and `keeper`. Nothing else: no auto-pick flag, and no original owner for a traded
  pick. A league with no 2025-26 entry raises `NotFound`.
- **Settings:** `ESPN::Read::LeagueSettings#fetch(league_id, season: 2026)` now falls back to
  `leagueHistory` (ADR 0137 there). It gives that season's `:scoring`, `:roster_slots` and `:teams`
  (name and owners' display names). It leaves out member IDs (SWIDs) on purpose, and it has no
  draft order.
- **Rosters:** `ESPN::Read::Rosters#fetch(league_id, season: 2026)` returns `FantasyTeam`s whose
  `owner_ids` are the members' SWIDs. These are end-of-season rosters, not draft-day ones.
- **Points and games:** `RescoreHistory` (ADR 0003) rescores raw stat lines under a set of
  `ScoringRules`, taking hockey's counting stats and games played from the NHL. C2-08 added
  `games_played`.

The issue asks the ADR to settle which season's rules apply and how keepers, traded picks and
auto-picks are shown. Finding the user's own team (through the SWID cookie) is a fifth question,
since the plan reviews "the user's picks" and the issue "every manager's picks".

## Decision

### Scoring: the league's 2025-26 rules

Points are 2025-26 stat lines rescored under the league's **2025-26** settings
(`LeagueSettings#fetch(id, season: 2026)` → `ScoringRules.from_settings`). That is what the managers
drafted for, so a pick is judged by the game it was made in. If the league changed its scoring since,
the page shows the season's rules (a one-line note: "scored under this league's 2025-26 rules"). C2-12
scores the board under the same rules, so the two pages agree.

### What a player's "finish" is

A player's full 2025-26 **regular-season** total and games played, under those rules, no matter
who rostered him during the season. Not points scored while on the drafting team, and not prorated
(ADR 0003's `points` stays a total). A drafted player with no 2025-26 line (didn't play) shows 0
points and 0 games and is flagged. A player ID the pool can't name shows as "ESPN player
#&lt;id&gt;", with no points.

### The missed-time flag

Skaters and goalies are flagged the way C2-04 flags them ([ADR 0005](0005-value-over-replacement.md),
PR #33), so the review and the board mark the same players:

- **Skaters:** fewer than 60 games played in 2025-26 (`ValueBoard::MISSED_GAMES[:hockey]`).
- **Goalies:** no games cutoff. Each gets a role from games played as a share of the season's games
  (`ValueBoard::GOALIE_ROLES`: *starter* at 60% or more, *shared* 1A/1B from 35%, *backup* below), and
  is flagged only when the 2025-26 role dropped from 2024-25. The page shows the role, so a 1A/1B
  tandem reads as two shared goalies, not two flags. This needs goalies' 2024-25 games played too,
  which `RescoreHistory` already reads with `seasons: [2025, 2026]`.

The role and threshold logic is reused, not copied: if it's still private in `ValueBoard` when this
is built, it moves to a small public helper both call. Thresholds stay C2-04's placeholders. It's a
flag only; points aren't adjusted.

### Keepers

Keepers stay **in place** at the pick ESPN recorded for them, marked "Keeper", and are scored like
any other pick. They're part of what each manager's roster was. C2-12 treats them differently: no
choice was made at a keeper's pick, so it gets no best-available comparison, and kept players are
off the board from the start.

### Traded picks

Each pick shows the **team that made it**, which is what `DraftPick#team_id` records. No "traded"
mark: neither the draft nor the settings say whose pick it was originally, and guessing from round
one's order breaks on keepers and on linear drafts. If the maintainer wants the mark, it's a
consumer request in `sports_ingest` (the draft order from ESPN's draft settings), filed `proposed`.

### Auto-picks

**Not shown.** `DraftPick` has no auto-pick flag. They matter more to C2-12 (an auto-pick wasn't
the manager's judgment) than here. Same route as traded picks if wanted: a `proposed` consumer
request in `sports_ingest` to read ESPN's per-pick auto-draft field, then a mark on this page.

### The user's own team

The app finds it at run time by matching the configured SWID (`SPORTS_INGEST_ESPN_SWID`) against
each 2025-26 `FantasyTeam#owner_ids`, compared case-insensitively with braces as ESPN writes them.
Only the matched team ID leaves that comparison: no SWID reaches the page, a log line or an error.

The page lists **every manager's picks** (the issue), with the user's picks highlighted, and a
"My picks" filter (`?team=mine`). If no team matches (the user joined the league later, or the
cookies belong to someone else), the page says "Your team wasn't found in this league's 2025-26
season" and shows everyone's picks. Demo mode marks one invented team as the user's.

### The page

- **Route:** `GET /leagues/hockey/:league_id/draft-review`, linked from the hockey league's page.
  Football leagues don't get the link until C2-13.
- **The season is fixed to 2025-26** (ESPN `fhl` 2026) as a constant in one place, not a URL
  parameter; C2-13 and 2026-27 can open that up.
- **One table in draft order:** overall pick, round and pick in round, team (name, owners), player,
  position, 2025-26 points, games played, goalie role, and marks (Keeper, missed time). Team and
  player names come from ESPN at run time and are escaped (ADR 0020).
- **Empty and error states:** a league with no 2025-26 season (`NotFound` from `Drafts#history`)
  shows "No history for this season"; a draft that ESPN says wasn't completed (`drafted` false)
  shows "This league's 2025-26 draft wasn't completed"; auth and other ESPN errors use ADR 0020's
  error pages.
- **Code:** a `DraftTools::DraftReview` class that takes the draft, settings, rosters and rescored
  seasons and returns rows, so it's testable offline without the web layer, plus a source object the
  app calls (live: `sports_ingest`; demo: invented fixture JSON), as ADR 0020 does for leagues.

## Alternatives considered

- **Score under the current (2026-27) rules.** What ADR 0003 does for projecting next season, and it
  would make the review comparable with the upcoming board. But it judges a 2025 pick by rules the
  manager didn't draft for. The current rules are the board's concern (C2-04, C2-14), not the
  review's.
- **Points only while on the drafting team.** Closer to "what did this pick give the manager", but it
  mixes in trades and drops made after the draft, and needs weekly rosters we don't read.
- **Leave keepers out.** Simpler for C2-12, but the review then misses part of each manager's draft.
- **Infer traded picks from round-one order.** Breaks on keepers, linear drafts and mid-draft
  trades, and would be wrong without saying so.
- **Show only the user's picks.** What the plan's summary said, but the issue asks for every
  manager's, and C2-12 scores every manager. The filter gives the user's view in one click.
- **Find the user's team by display name.** Names aren't unique or stable, and the user would have
  to type theirs in.

## Consequences

- C2-11 needs nothing new from `sports_ingest`. Traded-pick and auto-pick marks are deferred, with a
  `proposed` consumer request filed only if the maintainer wants them.
- C2-12 reuses `DraftReview`'s rows and adds best-available columns. It must skip keepers' picks and
  remove kept players from the board before the first pick.
- The page reads the player pool, NHL season stats and the player map for 2025-26 on first load.
  `sports_ingest`'s cache makes later loads quick; the first can take several seconds.
- The flag depends on C2-04 (PR #33) merging first, or on whichever of the two lands second
  extracting the shared helper.
- Real leagues are checked only in a local run with the maintainer's own cookies, shown to him
  privately. The PR's click-through uses demo mode, so no real league, team or manager appears in
  GitHub.
