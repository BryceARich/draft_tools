# Setup and reference

## Fresh machine (Mac)

```bash
xcode-select --install        # skip if already installed
brew install mise libyaml openssl@3 git
echo 'eval "$(mise activate zsh)"' >> ~/.zshrc && exec zsh
git clone https://github.com/BryceARich/draft_tools.git
cd draft_tools
bin/setup
bundle exec rspec
bin/server --demo             # then open http://127.0.0.1:9292
```

`bin/setup` installs Ruby from `.ruby-version` and the gems, lets mise read `.ruby-version`, and turns
on the pre-commit licensed-data guard. `bin/server --demo` serves invented leagues and needs no
cookies. For your own leagues, set the ESPN cookies in that shell first (step 1 of the runbook in
[`RESUME.md`](RESUME.md)) and run `bin/server`. Ctrl-C stops it.

## Commands

| What | Command |
|---|---|
| Tests | `bundle exec rspec` |
| The app on `127.0.0.1:9292` (`--demo`: invented leagues, no cookies; `--port N`) | `bin/server` |
| Save a league's draft snapshot outside the repo (needs cookies, once while online) | `bin/snapshot GAME LEAGUE_ID` (the current season) |
| The app with no ESPN calls, only leagues with a saved snapshot | `bin/server --offline` |
| Where snapshots and draft progress are kept (outside the repo; default `~/.draft_tools`) | `DRAFT_TOOLS_DIR` environment variable |
| Check for licensed data | `script/licensed-data-guard --all` (the hook checks staged files) |
| Issues with blockers closed, not waiting as `proposed` (`--all` for the rest) | `script/claude/ready-issues` |
| Start sessions for them (Claude desktop app) | `/spawn_unblocked [max] [--dry-run]` |
| Check changelog fragments (CI) / print what they'd compile to | `script/changelog check` / `script/changelog preview` |
| Check ADR files (CI) | `script/adr-index check` |
| Re-run ADR 0051's matched late-round test on your own leagues (ESPN cookies; output outside the repo) | `OUT=DIR ROOM=real\|same script/late_gap_matched.rb` |
| Compile fragments into `CHANGELOG.md` and rewrite the ADR index (maintainer, on `main`) | `script/changelog compile C2`, then refresh `docs/RESUME.md` |

## Protecting `main` (maintainer, once)

`.github/rulesets/main.json` is the "Protect main" ruleset: one approving review from a code owner
(`.github/CODEOWNERS`), no deletion or force-push, and the `Licensed-data guard` and `Specs` checks must
pass. GitHub does not apply a ruleset file by itself. The maintainer imports it once, either under
Settings → Rules → Rulesets → New ruleset → Import a ruleset, or:

```bash
gh api repos/BryceARich/draft_tools/rulesets --method POST --input .github/rulesets/main.json
```

Claude sessions never import it. Repository admins can bypass it on their own PRs only (`bypass_mode:
pull_request`), because GitHub does not allow approving your own PR. If a workflow job is renamed, update
the `context` names in the file and re-import.

## Getting back picks a refresh lost

When the Refresh data button loses picks (a player is missing from ESPN's new pool), the board says so and
copies the old files beside the saved ones, with `.replaced-<date>-<time>` added to their names. They sit in
`$DRAFT_TOOLS_DIR` (default `~/.draft_tools`): `snapshots/<game>-<league>-<season>.json` and
`progress/<game>-<league>-<season>.json`. To go back:

1. Stop `bin/server`.
2. In both folders, rename the newest `.replaced-` copy over the file without the suffix (`mv` the copy to
   the plain name).
3. Start `bin/server` again; the board opens on the old data with the old picks.

Nothing deletes these copies.

## Where things live

| Path | Contents |
|---|---|
| `README.md` | Index of the docs |
| `CLAUDE.md`, `CONTRIBUTING.md` | Rules and workflow |
| `lib/` | `DraftTools` code (`scoring_rules.rb`, `rescore_history.rb`, `projection_blend.rb`); the app in `web/` (Roda app, views, CSS, demo leagues) |
| `bin/` | `setup`, `server` |
| `docs/` | RESUME, SETUP, ARCHITECTURE, ADRs; one file per topic |
| `changelog.d/` | One changelog fragment per PR (ADR 0032) |
| `.github/` | Issue and PR templates, CODEOWNERS, CI, `rulesets/main.json` |
| `script/licensed-data-guard`, `.githooks/` | Licensed-data guard and its hook |
| `script/changelog`, `script/adr-index`, `script/lib/` | Changelog fragments and the generated ADR index |
| `.claude/commands/`, `script/claude/` | `/spawn_unblocked` and the script it uses |
| Exports, snapshots | **Outside the repo**; `/data/`, `/exports/`, `/snapshots/` are gitignored |
