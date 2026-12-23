# Architecture

> **Status:** plan, plus `ScoringRules` (C2-01), `RescoreHistory` (C2-02), `ProjectionBlend` (C2-03), `ValueBoard` (C2-04) and the app shell (C2-10) in `lib/`. When code lands and differs, update this file in the
> same PR.

```mermaid
flowchart LR
    lib["sports_ingest<br/>ESPN, stats, projections"] --> rules["Scoring rules<br/>C2-01"]
    lib --> history["Rescored history<br/>C2-02"]
    rules --> history
    history --> blend["Projection blend<br/>C2-03"]
    lib --> blend
    blend --> value["Value over replacement<br/>C2-04"]
    value --> board["Draft board UI<br/>C2-05"]
    board --> mock["Mock draft board<br/>C2-06"]
```

- **Input** comes only from `sports_ingest`, live or from a snapshot. This repo doesn't fetch,
  cache or match players itself.
- **Scoring rules** (`lib/draft_tools/scoring_rules.rb`) come from ESPN league settings or a JSON file,
  keyed by ESPN stat abbreviation. `#diff` compares two.
- **Rescored history** (`lib/draft_tools/rescore_history.rb`) scores the last N seasons' raw stat lines
  under the rules ([ADR 0003](adr/0003-rescore-history.md)). Each season also carries games played and points per game (a rate for interpretation; `points` is never prorated).
- **Projection blend** (`lib/draft_tools/projection_blend.rb`) weights ESPN's projection and past seasons' rescored points into `projected_points` ([ADR 0004](adr/0004-projection-blend.md)); missing components are renormalised away.
- **Value board** (`lib/draft_tools/value_board.rb`) values each player over a replacement-level player at their best eligible position, from the league's team count and roster slots, bench included ([ADR 0005](adr/0005-value-over-replacement.md)). Games played and goalie roles are shown and flagged, never used to adjust. Whether hockey also needs categories valuation is open (C2-07).
- **Output** that includes licensed data stays outside the repo
  ([ADR 0001](adr/0001-scaffold-and-licensed-data-guard.md)).

- **The gem** is a git dependency on `sports_ingest` `main`, locked in `Gemfile.lock` ([ADR 0002](adr/0002-scoring-rules-json-and-gem-dependency.md)).

- **The app** (`lib/draft_tools/web/`, started by `bin/server`) is a Roda app with ERB views on Puma,
  bound to `127.0.0.1` ([ADR 0020](adr/0020-roda-app-shell.md)). `/` lists the leagues by game and
  `/leagues/:game/:league_id` shows one; later pages are branches under it, with the league already
  loaded. It takes a league source: `LeagueSource` (the gem's `ESPN::Read::Leagues`, the user's
  cookies) or `DemoLeagueSource` (invented leagues in `web/demo/leagues.json`). ESPN errors are pages,
  per game, never stack traces or cookie values.
- **The draft review** (`/leagues/:game/:league_id/draft-review`, C2-11, football in C2-13) shows a season's picks with
  how each player finished, scored under that season's rules ([ADR 0022](adr/0022-draft-review-by-season.md)).
  `DraftTools::DraftReview` (`lib/draft_tools/draft_review.rb`) joins the draft, teams and rescored
  season into rows; `Web::ReviewSource` reads them from ESPN and `Web::DemoReviewSource` from
  `web/demo/draft_review.json` (hockey) and `web/demo/draft_review_football.json`. Football runs the
  same code: positions, the games-played stat and the missed-time threshold are the only per-game
  differences ([ADR 0025](adr/0025-football-review-and-backtest.md)).
- **The live draft board** (`/leagues/:game/:league_id/draft-board`, C2-06, [ADR 0007](adr/0007-live-draft-board.md))
  runs a draft from a saved snapshot, with the network off. `DraftSnapshot` (`lib/draft_tools/draft_snapshot.rb`)
  is plain data (the board, slots, teams); it refuses to save inside a git working tree. `LiveDraft` is the
  pure draft logic (who is on the clock, picks, undo, the best left, `by_position` for the board's
  one-column-per-position view, with the single list as a toggle). `TierView` shades tiers and works out the cost of waiting for the board, using `CostOfWaiting`, which the backtest's `:tiers` ranking shares. `Web::ReviewSource#snapshot` builds a
  snapshot from ESPN (`bin/snapshot`), `Web::SnapshotStore` keeps snapshots and each draft's progress outside
  the repo, and `Web::DraftSessions` holds the drafts in memory (changes one at a time, saved atomically after
  every pick; its `refresh` rebuilds the snapshot on a background thread, reading past the gem's cache,
  and replays the picks onto it). The board always shows the current season's draft.
  `bin/server --offline` lists only leagues with a current-season snapshot.
