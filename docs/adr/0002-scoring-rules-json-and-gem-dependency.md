# 0002. Key scoring rules by ESPN abbreviation, and depend on the gem from GitHub

- **Status:** Proposed
- **Date:** 2026-12-19
- **Issue:** #2

## Context

C2-01 loads a league's scoring from ESPN settings or from a JSON file shaped like the ScoringSystem
tab of the FantasyDraft2026 sheet, and the two must be comparable ("matches ESPN"). The tab is one
label and one points value per row, labelled with the sheet's own column names (`PassingYDS`,
`ReceivingREC`, ...). ESPN settings are stat IDs, which `sports_ingest` names with abbreviations
(`PY`, `REC`). `ARCHITECTURE.md` also left open how this app depends on the gem.

## Decision

- `DraftTools::ScoringRules` holds points keyed by the library's ESPN abbreviations, plus per-slot
  overrides (D/ST tiers) and roster slots. It reads `LeagueSettings` output (`.from_settings`), the
  tab shape (`.from_scoring_system`) and its own JSON (`.from_json` / `#to_json`).
- A table maps the tab's labels to abbreviations. A tab row with no known stat is skipped at 0
  points and raises otherwise, so a rule is never dropped silently. Labels are added as the real
  tab is checked.
- `#diff` lists the stats two rule sets score differently, so the tab can be checked against ESPN.
- The Gemfile uses `gem "sports_ingest", github: ..., branch: "main"`; `Gemfile.lock` pins the commit.

## Alternatives considered

- **Key by stat ID.** Matches ESPN exactly but is unreadable in a hand-edited JSON file.
- **Key by the tab's labels.** Matches the sheet, but the labels aren't unique per sport, and the
  library has no name for them.
- **Path dependency on a local checkout.** Fine locally, breaks CI and a fresh clone.
- **A released gem.** The library isn't published; a git dependency gets the same result.

## Consequences

- Updating the library means `bundle update sports_ingest` and a commit of the lock file.
- The tab label table starts small and grows when the real tab is checked.
- Tab JSON for hockey needs its own label table; football's is the only one so far.
