# 0022. Show a league's draft review for any season, picks in draft order, scored under that season's rules

- **Status:** Accepted
- **Date:** 2026-12-20
- **Issue:** #22

## Context

C2-11 adds the first page under a selected league (ADR 0020's `r.on "leagues", ...` tree): a review
of a hockey league's draft. For every pick it shows who was taken, by whom, and how that player's
season actually went. It opens on 2025-26 (the issue), and one click moves to another season the
league played or to the current one (maintainer, 2026-12-20). The backtest (C2-12) builds on it by adding the board's best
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

### Scoring: the league's rules for the season shown

Points are the season's stat lines rescored under the league's settings **for that season**
(`LeagueSettings#fetch(id, season:)` → `ScoringRules.from_settings`); for 2025-26 that's `season: 2026`. That is what the managers
drafted for, so a pick is judged by the game it was made in. If the league changed its scoring since,
the page shows the season's rules (a one-line note: "scored under this league's 2025-26 rules"). C2-12
scores the board under the same rules, so the two pages agree.

### What a player's "finish" is

A player's full **regular-season** total for that season and games played, under those rules, no matter
who rostered him during the season. Not points scored while on the drafting team, and not prorated
(ADR 0003's `points` stays a total). A drafted player with no line that season (didn't play) shows 0
points and 0 games and is flagged. A player ID the pool can't name shows as "ESPN player
#&lt;id&gt;", with no points.

### The missed-time flag

Skaters and goalies are flagged the way C2-04 flags them ([ADR 0005](0005-value-over-replacement.md),
PR #33), so the review and the board mark the same players:

- **Skaters:** fewer than 60 games played that season (`ValueBoard::MISSED_GAMES[:hockey]`).
- **Goalies:** no games cutoff. Each gets C2-04's role for the season (starter, shared 1A/1B or
  backup, read against his team's other goalies, as ADR 0005 settles it) and is flagged only when
  that role dropped from the season before. The page shows the role, so a real 1A/1B pair reads as
  two shared goalies, not two flags. This needs the previous season's goalie games too.
- **Goalies who moved up** (backup to shared or starter, shared to starter) get a positive
  "Role up" mark in green, the good-news side of the same comparison (maintainer, 2026-12-20).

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
each `FantasyTeam#owner_ids` for the season shown, compared case-insensitively with braces as ESPN writes them.
Only the matched team ID leaves that comparison: no SWID reaches the page, a log line or an error.

The page lists **every manager's picks** (the issue), with the user's picks highlighted, and a
"My picks" filter (`?team=mine`). If no team matches (the user joined the league later, or the
cookies belong to someone else), the page says "Your team wasn't found in this league that
season" and shows everyone's picks. Demo mode marks one invented team as the user's.

### The page

- **Route:** `GET /leagues/hockey/:league_id/draft-review`, linked from the hockey league's page.
  Football leagues don't get the link until C2-13.
- **A season picker on the page.** The season is the `?season=` ESPN ID the app shell already
  carries on league pages (ADR 0020; under `/leagues/hockey/...` it names one game, so it's
  unambiguous). With none, the page opens on the **last completed season**
  (`Season.current(:hockey) - 1`, 2025-26 today). A row of links above the table goes to the
  current season and the three before it (matching `RescoreHistory::DEFAULT_LOOKBACK`), plus
  "earlier" and "later" arrows, each one click. A season the league didn't play shows "No history
  for this season". The gem has no list of a league's past seasons, so the links don't hide seasons
  the league missed; a `proposed` consumer request can add that later if it gets in the way.
- **The league is found even when the account's list doesn't have that season.** The app shell
  looks a league up in the account's league list for the season asked for, and ESPN's list may
  hold only the seasons the account is in now. A past season falls back to the current season's
  list, so `?season=` on a league page still opens the league.
- **Past and current seasons read differently.** A past season's draft comes from
  `Drafts#history`; the current season's from `Drafts#fetch` (history 404s on the current season,
  ADR 0137 in `sports_ingest`). Settings and rosters already pick the right endpoint.
- **The current season is in progress,** so its points and games are **to date**. The page says
  "season in progress, points to date" and shows no missed-time flags or goalie roles for it, since
  nobody has reached 60 games yet. Before the current season's draft, the page says the draft
  hasn't happened.
- **One table in draft order:** overall pick, round and pick in round, team (name, owners), player,
  position, the season's points, games played, goalie role, and marks (Keeper, missed time). Team and
  player names come from ESPN at run time and are escaped (ADR 0020).
- **Empty and error states:** a league with no draft for the season (`NotFound`)
  shows "No history for this season"; a draft that ESPN says wasn't completed (`drafted` false)
  shows "This league's draft for that season wasn't completed"; auth and other ESPN errors use ADR 0020's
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
- **Fix the page to 2025-26.** What the issue asked, but the maintainer wants one click to other
  seasons, and the page needs nothing new to take a season.
- **Fold #34 (a per-game season picker on the home page) into this.** #34 solves `/` showing two
  games at once; a league page has one game, so `?season=` already works here. #34 stays its own
  `proposed` ticket, and its switcher can link to this page with the same parameter.
- **Show only the user's picks.** What the plan's summary said, but the issue asks for every
  manager's, and C2-12 scores every manager. The filter gives the user's view in one click.
- **Find the user's team by display name.** Names aren't unique or stable, and the user would have
  to type theirs in.

## Consequences

- C2-11 needs nothing new from `sports_ingest`. Traded-pick and auto-pick marks are deferred, with a
  `proposed` consumer request filed only if the maintainer wants them.
- C2-12 reuses `DraftReview`'s rows and adds best-available columns. It must skip keepers' picks and
  remove kept players from the board before the first pick.
- The page reads the player pool, NHL season stats and the player map for the season (and the one
  before, for goalie roles) on first load. `sports_ingest`'s cache makes later loads quick; the first
  load of each season can take several seconds.
- Goalie roles come from C2-04 through `ValueBoard#goalie_report`, the same reading `#build`
  uses, from games played in the season and the one before. Until the app has the NHL join, they're
  read from each goalie's share of the season alone, not against his teammates. `MISSED_GAMES` is
  C2-04's constant.
- Hockey points use ESPN's stat lines for now. ADR 0003's NHL override needs a league-wide player
  matcher (`Identity::Matcher` over every NHL roster), which nothing in the app builds yet; it's a
  follow-up shared with C2-04's live board.
- Real leagues are checked only in a local run with the maintainer's own cookies, shown to him
  privately. The PR's click-through uses demo mode, so no real league, team or manager appears in
  GitHub.
