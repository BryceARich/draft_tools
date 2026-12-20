# Picking back up

Start here after time away. Setup and commands are in [`SETUP.md`](SETUP.md).

_Last updated: 2026-12-20 (C2-09)._

## Current status

C2-00 (scaffold), C2-01 (`DraftTools::ScoringRules`, ADR 0002), C2-02 (`DraftTools::RescoreHistory`,
ADR 0003), C2-08 (games played) and C2-03 (`DraftTools::ProjectionBlend`, ADR 0004) are library
classes. C2-09 found ESPN's 2025-26 projections are preseason, so the backtest uses them (ADR 0019).
**There is no app to run yet**, so setup ends at passing specs. C2-10 (#20) builds the first
page, a league switcher with a demo mode, and runs it on a clean machine from `SETUP.md`.

The C2 plan: prove the draft approach on a local page before the 2027 drafts, hockey first. A 2025-26
hockey draft review leads to a backtest (best available at each pick vs. how players finished), then
the same for football, ending in a live-board dry run. Nothing league-specific enters git; leagues come
from whoever's ESPN cookies are set.

## Next issues

All are on GitHub: <https://github.com/BryceARich/draft_tools/issues>.

Issues labeled `proposed` wait for the maintainer (see `CLAUDE.md`, "Workflow rules").
`script/claude/ready-issues --all` shows what is ready now and why the rest isn't; `/spawn_unblocked`
starts it.

| Issue | Waits on |
|---|---|
| C2-10 App shell with league switcher (#20) | Nothing: decision first |
| C2-04 Value over replacement (#5) | `sports_ingest#137` (past-season settings and rosters) |
| C2-11 2025-26 draft review (#22) | #20, `sports_ingest#137` |
| C2-14 Value board as of a past date (#23) | #5 |
| C2-12 Backtest: best available at each pick (#24) | #22, #23 |
| C2-13 Football review and backtest (#25), C2-06 Live draft board and dry run (#7) | #24 |
| C2-07 Hockey categories (#8), and `proposed` #26, #27 | Later |

## Yearly draft-prep runbook

Once per draft season, in order. Steps marked _pending_ can't run yet; the issue that builds each one
replaces its text with the real command.

1. **Refresh ESPN cookies.** Log in at `fantasy.espn.com`, open the browser's developer tools
   (Application or Storage → Cookies), and copy `espn_s2` and `SWID` (keep the braces). In zsh, which
   keeps the values out of shell history:

   ```zsh
   read -rs "SPORTS_INGEST_ESPN_S2?espn_s2: "; export SPORTS_INGEST_ESPN_S2
   read -rs "SPORTS_INGEST_ESPN_SWID?SWID: "; export SPORTS_INGEST_ESPN_SWID
   ```

   To check them, run `bin/console` in a `sports_ingest` checkout from that same shell and, with your
   league ID and season (football: start year; hockey: end year):

   ```ruby
   require "sports_ingest/espn"
   SportsIngest::ESPN::Client.new(game: :football).league(LEAGUE_ID, season: 2026, views: %w[mSettings])
   ```

   Bad or expired cookies on a private league raise `SportsIngest::AuthError`.
2. **Take a snapshot** _(pending: `sports_ingest` M7-01)_. Write the player pool, stats, projections
   and league settings to a dated folder **outside this repo**. It can hold licensed data.
3. **Load the scoring rules.** `DraftTools::ScoringRules.from_settings(...)` from ESPN league
   settings, or `.from_json(...)` from a saved file; save with `#to_json`. `saved.diff(espn_rules)` should be `{}`. Check the result against ESPN's scoring page.
4. **Run a mock draft** _(pending: C2-06)_. Do one from the snapshot with the network off
   (`sports_ingest` M7-02) before draft day.

## Known gotchas

- **Past-season ADP is gone from ESPN.** The public pool shows 230.0 for every player once a season
  is over, so save ADP in a dated snapshot before the season if you want it later (ADR 0019).
- **ESPN cookies expire.** Auth errors mean it's time for step 1 again.
- **Season names differ:** 2026-27 hockey is `2027` on ESPN, the 2026 football season is `2026`.
- **Claude sessions** may get macOS's Ruby 2.6. Use `mise exec -- bundle exec rspec`.
