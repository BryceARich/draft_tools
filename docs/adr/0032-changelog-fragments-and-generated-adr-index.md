# 0032. Keep changelog entries in fragments, generate the ADR index, and stop editing RESUME in PRs

- **Status:** Proposed
- **Date:** 2026-12-20
- **Issue:** #32

## Context

Issues now run in parallel, one session and one PR each (`/spawn_unblocked`). Almost every PR
edited the same three places: the top of "Unreleased" in `CHANGELOG.md`, the last row of the index
table in `docs/adr/README.md`, and the status and "Next issues" sections of `docs/RESUME.md`. So the
second PR to merge always conflicted (PRs 28, 29 and 30). `sports_ingest` hit the same thing and
solved it in its [ADR 0072](https://github.com/BryceARich/sports_ingest/blob/main/docs/adr/0072-changelog-fragments-and-issue-numbered-adrs.md).
ADRs here are already numbered after their issue, so only the shared files are left.

## Decision

1. **Changelog fragments.** A PR adds `changelog.d/<issue>.md` (or `<issue>-<slug>.md`), holding
   Keep a Changelog `### Type` sections and `- entry` lines, instead of editing `CHANGELOG.md`.
   `script/changelog check` (in CI) fails if a fragment or "Unreleased" doesn't parse.
   `script/changelog compile LABEL` folds every fragment, plus anything still under "Unreleased",
   into a `## [LABEL] - date` section and deletes the fragments. The app has no versions, so the
   label is whatever the maintainer picks, for example the milestone (`C2`), and compiling happens
   when he wants, on `main`.
2. **Generated ADR index.** `script/adr-index write` rewrites the table in `docs/adr/README.md` from
   each ADR's `# NNNN. Title` and `- **Status:**` lines; `compile` runs it too. PRs don't touch the
   table. `script/adr-index check` (in CI) fails only if an ADR file is malformed; a stale or
   incomplete table is reported, never an error.
3. **RESUME.md is refreshed at compile time, not per PR.** The maintainer (or a Claude session he
   asks) updates its status and "Next issues" in the same commit as `compile`. Between compiles,
   `script/claude/ready-issues --all` is the live view of what's next, and a PR that changes what
   RESUME should say says so in its description. Generating "Next issues" from `ready-issues` was
   the other option; it needs GitHub access to build a doc and loses the hand-written "Waits on"
   notes, so it's left for later if the manual refresh proves a chore.
4. **Plain scripts, not rake.** `sports_ingest` uses rake tasks; this repo has no `Rakefile` and no
   `rake` in `Gemfile.lock`, and its other tooling lives in `script/`. The library code is ported
   almost unchanged into `script/lib/`.

Existing "Unreleased" entries stay in `CHANGELOG.md` and are folded in at the first compile. The
index table is left as it is until then.

## Alternatives considered

- **Keep editing the shared files and rebase on conflict.** Works, but costs a rebase per parallel
  PR, and the conflicts are pure noise.
- **`merge=union` in `.gitattributes`.** GitHub's merge button ignores merge drivers, so PRs still
  show as conflicting.
- **Fail CI when the ADR index is stale.** Every PR adding an ADR would then add a row at the same
  place and conflict again; `sports_ingest` chose to let the table lag for the same reason.
- **Rake tasks, as in `sports_ingest`.** Adds a gem and a `Gemfile.lock` change that every open PR
  would have to rebase over, for no gain over two scripts.

## Consequences

- Two PRs that each add a fragment and an ADR touch only new files, so they merge in either order
  without conflicts.
- "Unreleased" in `CHANGELOG.md` and the ADR index lag until the next compile; `script/changelog
  preview` and `script/adr-index check` show what's pending.
- `docs/RESUME.md` can be out of date between compiles. `ready-issues --all` covers what's next.
- On the first `adr-index write`, the rows for ADRs 0002 to 0004 take the titles in the ADR files,
  which differ slightly from the hand-written ones.
- `CLAUDE.md`, `CONTRIBUTING.md`, `docs/SETUP.md`, `/spawn_unblocked`'s prompt and the Definition of
  Done in the issue and PR templates describe the new flow.
