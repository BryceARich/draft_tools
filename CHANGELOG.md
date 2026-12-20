# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- `DraftTools::ValueBoard`: value over replacement for a points league from its team count, roster
  slots and position limits, bench included, at each player's best eligible position. Shows games
  played, flags missed time (scaled for short seasons), and gives goalies a starter, shared or
  backup role. ADR 0005 (C2-04).
- Docs and conventions scaffold: README index, `CLAUDE.md`, `CONTRIBUTING.md`, `docs/` (RESUME with
  the yearly draft-prep runbook, SETUP, ARCHITECTURE, ADRs), issue and PR templates, and the
  licensed-data guard (script, pre-commit hook, CI) copied from `sports_ingest`. ADR 0001 (C2-00).
- `/spawn_unblocked` and `script/claude/ready-issues`, adapted from `sports_ingest`: start a Claude
  session for each issue whose blockers, here or in another repo, have closed.
- `DraftTools::ScoringRules` (C2-01): scoring rules from ESPN league settings, saved and loaded as
  JSON keyed by stat abbreviation, with `#diff` to compare two rule sets.
  The app now depends on `sports_ingest` from GitHub. ADR 0002.
- `DraftTools::RescoreHistory` (C2-02): last N seasons (default 3) of actual ESPN stat lines scored
  under a `ScoringRules`. Hockey takes the stats the NHL publishes from the NHL API, and only the
  rest (hits, blocks, faceoffs) from ESPN. ADR 0003.
- `RescoreHistory::Season` gains `games_played` and `points_per_game` (C2-08): NHL games for hockey,
  ESPN `GP` otherwise; `points` stays the unprorated total.
- `DraftTools::ProjectionBlend` (C2-03): one `projected_points` per player, blending ESPN's projection
  with the last N seasons' rescored actuals by configurable weights, renormalised over what each
  player has. ADR 0004.
- `.github/rulesets/main.json` ("Protect main": code-owner approval, required `Licensed-data guard` and
  `Specs` checks, no deletion or force-push), modelled on `nhl_scoreboard`; the maintainer imports it
  once, see `docs/SETUP.md`. The `CODEOWNERS` comment now says approval is required (#13).
- Proposed gate (C2-15): `ready-issues` and `/spawn_unblocked` skip issues labeled `proposed`, and
  issues whose `proposed` label anyone but BryceARich removed, checked in the issue's events; `--all`
  says why. `CLAUDE.md` gains the workflow rules (tickets approved in conversation, `proposed`
  follow-ups, `needs-decision` draft PRs, review before ready). Spawned sessions see the issue's
  labels. ADR 0021.
- ADR 0019 (C2-09): ESPN's 2025-26 hockey projections are preseason, so the backtest uses them.
  ESPN's public 2025-26 ADP is gone; the league's own draft order is the comparison bar instead.

### Changed

- ADRs 0001 to 0004 are Accepted, and an ADR is now accepted when the maintainer approves it.
