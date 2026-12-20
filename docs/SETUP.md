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
```

`bin/setup` installs Ruby from `.ruby-version` and the gems, lets mise read `.ruby-version`, and turns
on the pre-commit licensed-data guard. There is no app to start yet ([`RESUME.md`](RESUME.md)).

## Commands

| What | Command |
|---|---|
| Tests | `bundle exec rspec` |
| Check for licensed data | `script/licensed-data-guard --all` (the hook checks staged files) |
| Issues with blockers closed, not waiting as `proposed` (`--all` for the rest) | `script/claude/ready-issues` |
| Start sessions for them (Claude desktop app) | `/spawn_unblocked [max] [--dry-run]` |
| Check changelog fragments (CI) / print what they'd compile to | `script/changelog check` / `script/changelog preview` |
| Check ADR files (CI) | `script/adr-index check` |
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

## Where things live

| Path | Contents |
|---|---|
| `README.md` | Index of the docs |
| `CLAUDE.md`, `CONTRIBUTING.md` | Rules and workflow |
| `lib/` | `DraftTools` code (`scoring_rules.rb`, `rescore_history.rb`, `projection_blend.rb`) |
| `docs/` | RESUME, SETUP, ARCHITECTURE, ADRs; one file per topic |
| `changelog.d/` | One changelog fragment per PR (ADR 0032) |
| `.github/` | Issue and PR templates, CODEOWNERS, CI, `rulesets/main.json` |
| `script/licensed-data-guard`, `.githooks/` | Licensed-data guard and its hook |
| `script/changelog`, `script/adr-index`, `script/lib/` | Changelog fragments and the generated ADR index |
| `.claude/commands/`, `script/claude/` | `/spawn_unblocked` and the script it uses |
| Exports, snapshots | **Outside the repo**; `/data/`, `/exports/`, `/snapshots/` are gitignored |
