# Picking back up

Start here after time away. Setup and commands are in [`SETUP.md`](SETUP.md).

_Last updated: 2026-12-20 (C2-03)._

## Current status

C2-00 (scaffold), C2-01 (`DraftTools::ScoringRules`, ADR 0002) and C2-02 (`DraftTools::RescoreHistory`, ADR 0003) and C2-03 (`DraftTools::ProjectionBlend`, ADR 0004) are library classes. **There is no app to run yet**, so setup ends at passing specs.
Getting it running on a clean machine from this file is carried over to C2-05 (#6).

## Next issues

All are on GitHub: <https://github.com/BryceARich/draft_tools/issues>.

`script/claude/ready-issues --all` shows what is ready now; `/spawn_unblocked` starts it.

| Issue | Waits on |
|---|---|
| C2-04 Value over replacement (#5) | #4 (in review) |
| C2-05 Draft board UI (#6), C2-07 Hockey categories vs. points (#8) | #5 |
| C2-06 Mock draft board (#7) | #6 |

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
4. **Run a mock draft** _(pending: C2-05, C2-06)_. Do one from the snapshot with the network off
   (`sports_ingest` M7-02) before draft day.

## Known gotchas

- **ESPN cookies expire.** Auth errors mean it's time for step 1 again.
- **Season names differ:** 2026-27 hockey is `2027` on ESPN, the 2026 football season is `2026`.
- **Claude sessions** may get macOS's Ruby 2.6. Use `mise exec -- bundle exec rspec`.
