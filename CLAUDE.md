# CLAUDE.md

**Read [`docs/RESUME.md`](docs/RESUME.md) first** for status, next issues and gotchas. Setup is in
[`docs/SETUP.md`](docs/SETUP.md), the design in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

## What this project is

Draft tools for ESPN fantasy football and hockey. It is a consumer of the `sports_ingest` gem, which
does the fetching, caching and player matching. Don't re-implement those here; if the library lacks
something, open a consumer request in `sports_ingest`.

## Commands

```bash
bin/setup                          # Ruby, gems, pre-commit hook
bundle exec rspec                  # tests
bin/server [--demo] [--port N]     # the app on 127.0.0.1:9292; --demo needs no ESPN cookies
bin/snapshot GAME LEAGUE_ID        # save a draft snapshot outside the repo (needs cookies)
bin/server --offline               # only leagues with a saved snapshot; no ESPN calls
script/licensed-data-guard --all   # check tracked files for licensed data
script/claude/ready-issues --all   # issues ready to start, and why the others are not
script/changelog check             # changelog.d fragments parse (CI)
script/adr-index check             # every ADR has a title and Status line (CI)
```

When these change, update this list and `docs/SETUP.md` together.

## Conventions

- Keep docs small: the README is an index, and each topic has its own file under `docs/`.
- Specs run offline. Every public method gets a YARD comment.
- A decision with real alternatives gets an ADR, `docs/adr/NNNN-slug.md`, numbered after its issue.
- **PRs don't edit shared files** ([ADR 0032](docs/adr/0032-changelog-fragments-and-generated-adr-index.md)),
  so parallel PRs don't conflict. Every change adds a fragment, `changelog.d/<issue>.md`
  ([how](changelog.d/README.md)), instead of editing `CHANGELOG.md`. Don't edit the ADR index table in
  `docs/adr/README.md` (it's generated) or `docs/RESUME.md` (refreshed when the maintainer compiles the
  changelog). If your work changes what RESUME says, say so in the PR description.
- One branch per issue, named after its build order (`c2-01-scoring-rules`). Changes reach `main`
  only through PRs, never by direct push. The maintainer reviews and merges.
- Claude contributes as **BryceAIRich**, see [below](#claudes-github-identity).
- Secrets (`espn_s2`, `SWID`) come from the environment and are never committed or pasted in issues.

## Claude's GitHub identity

Claude's commits, pushes, PRs and comments are all made as the **BryceAIRich** account, so the
maintainer (BryceARich) can review and approve them. The maintainer's own account stays the active
`gh` login: never run `gh auth switch`, and don't rely on the machine's default git identity.

```bash
GH_TOKEN=$(gh auth token --user BryceAIRich) gh ...   # every gh call that writes
git -c user.name=BryceAIRich \
  -c user.email=360013208+BryceAIRich@users.noreply.github.com commit ...
git -c credential.helper= -c credential.helper='!f() { test "$1" = get && echo username=BryceAIRich && echo "password=$(gh auth token --user BryceAIRich)"; }; f' \
  push https://github.com/BryceARich/draft_tools.git <branch>
```

Before pushing, check `git log --format='%an <%ae> / %cn <%ce>' origin/main..HEAD` shows only BryceAIRich.

## The licensed-data rule

Evolving-Hockey and PuckPedia data is licensed to the user personally and **never enters git**: no
exports, and nothing derived from them (caches, snapshots, value boards). Keep all of it outside the
repo. Fixtures use the real column layouts with invented values. `script/licensed-data-guard` checks
this in a pre-commit hook and CI ([ADR 0001](docs/adr/0001-scaffold-and-licensed-data-guard.md)), but
it's a heuristic: if a staged file looks like a real export, stop and say so.

## Working on an issue

Read the issue and its "Blocked by" list, do only what it asks, check its Definition of Done, then
open a PR that says `Closes #N`, with a `changelog.d/<N>.md` fragment.

## Workflow rules

- **The maintainer approves tickets in conversation.** File a ticket without `proposed` only after
  BryceARich has agreed to it in the conversation; it starts once its blockers close.
- **Anything else Claude files gets `proposed`** and doesn't start. The maintainer approves it by
  removing the label; never remove `proposed` yourself. `ready-issues` checks the label's events.
- **Never file around an approved ticket.** If a follow-up would contradict one, add `proposed` to
  that ticket so it doesn't start, comment saying why, and ask the maintainer whether the plan still
  fits. He removes the label to approve it again.
- **`needs-decision` tickets** open a draft PR with only the ADR and your reading of the acceptance
  criteria, then wait for the maintainer's approval before writing code.
- **Review before ready.** Run the `code-review` skill before marking a PR ready. Page changes also get
  a browser click-through in demo mode (invented data only, so evidence can go in the PR), in
  addition to specs.
- **ADRs** move from Proposed to Accepted when the maintainer approves them.

**`/spawn_unblocked [max] [--dry-run]`**, run in the Claude desktop app after a merge, starts a session
in its own worktree for each issue `ready-issues` lists (at most 3 by default), with Remote Control on. Issues opened
by people with no role on the repo are skipped, and sessions read only comments by people
with one; keep it that way. Blockers can be in another repo (`BryceARich/sports_ingest#33`).
