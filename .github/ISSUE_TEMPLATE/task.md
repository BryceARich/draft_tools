---
name: Task
about: A unit of planned work from the build order (one branch, one PR)
title: "[C2-yy] "
labels: []
assignees: []
---

**Build order:** `C2-yy` · **Milestone:** C2 Draft tools

## Task

<!-- What to build or change, concretely. -->

## Acceptance criteria

<!-- How a reviewer can tell it works. Prefer things that can be checked. -->

## Blocked by

<!-- Issues that must merge first, as #123, or "Nothing." -->

Nothing.

## Definition of Done

- [ ] Tests added or updated; CI green
- [ ] Public methods have YARD comments (what, params, returns, raises, example)
- [ ] README / `docs/SETUP.md` / `docs/ARCHITECTURE.md` updated if setup, behavior, or structure changed
- [ ] An ADR in `docs/adr/` for any decision that had real alternatives
- [ ] A changelog fragment, `changelog.d/<issue>.md` (no edits to `CHANGELOG.md`, the ADR index or `docs/RESUME.md`)
