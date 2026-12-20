# Changelog fragments

Each PR adds one file here instead of editing [`CHANGELOG.md`](../CHANGELOG.md), so parallel PRs
don't conflict ([ADR 0032](../docs/adr/0032-changelog-fragments-and-generated-adr-index.md)).

- **Name:** `<issue>.md`, for example `32.md`. If one issue needs more than one, use
  `<issue>-<slug>.md`.
- **Content:** one or more [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) sections
  (`### Added`, `Changed`, `Deprecated`, `Removed`, `Fixed`, `Security`), each followed by
  `- ` entries. Wrap long entries onto lines indented by two spaces. End each entry with the
  build order, for example `(C2-04)`, or with the issue, `(#32)`, for tooling work.

```markdown
### Added

- Value over replacement for each player (C2-04).
```

Commands:

```bash
script/changelog check          # every fragment parses (CI runs this)
script/changelog preview        # print the section they'd compile to
script/changelog compile C2     # maintainer, on main: fold them into CHANGELOG.md, rewrite the ADR index
```

`compile` also folds in the entries still listed under "Unreleased" in `CHANGELOG.md`, then deletes
the fragments. Refresh `docs/RESUME.md` in the same commit.
