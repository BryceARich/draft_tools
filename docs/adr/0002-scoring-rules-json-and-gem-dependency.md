# 0002. Key scoring rules by ESPN abbreviation, and depend on the gem from GitHub

- **Status:** Proposed
- **Date:** 2026-12-19
- **Issue:** #2

## Context

C2-01 loads a league's scoring from ESPN settings or from a JSON file, and the two must be
comparable. ESPN settings are stat IDs, which `sports_ingest` names with abbreviations (`PY`,
`REC`). The maintainer's FantasyDraft2026 sheet has a ScoringSystem tab, but it was a proof of
concept: ESPN is the source of truth. `ARCHITECTURE.md` also left open how this app depends on the
gem.

## Decision

- `DraftTools::ScoringRules` holds points keyed by the library's ESPN abbreviations, plus per-slot
  overrides (D/ST tiers) and roster slots. It reads `LeagueSettings` output (`.from_settings`) and
  its own JSON (`.from_json` / `#to_json`), whose `scoring` maps abbreviations to points, so a file
  can also be written by hand.
- `#diff` lists the stats two rule sets score differently.
- A stat ID the library can't name raises instead of being dropped.
- The Gemfile uses `gem "sports_ingest", github: ..., branch: "main"`; `Gemfile.lock` pins the commit.

## Alternatives considered

- **Key by stat ID.** Matches ESPN exactly but is unreadable in a hand-edited JSON file.
- **Import the sheet's ScoringSystem tab (label => points).** Needs a label table guessed from
  truncated headers, for a sheet that was only a proof of concept. Add it later if there's a need.
- **Path dependency on a local checkout.** Fine locally, breaks CI and a fresh clone.
- **A released gem.** The library isn't published; a git dependency gets the same result.

## Consequences

- Updating the library means `bundle update sports_ingest` and a commit of the lock file.
- Checked once against a live league: the rules from ESPN settings matched ESPN's scoring page on
  all 47 football stats.
