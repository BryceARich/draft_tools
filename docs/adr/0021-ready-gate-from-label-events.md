# 0021. Start only issues the maintainer labeled `ready`, checked in the issue's events

- **Status:** Proposed
- **Date:** 2026-12-20
- **Issue:** #21

## Context

`/spawn_unblocked` used to start every issue whose blockers had closed. The maintainer wants to stay
the gate on what gets built, so Claude can file `proposed` follow-ups without them starting on their
own. Claude works as BryceAIRich, a collaborator that can add labels, so a label alone doesn't show who
approved the work.

## Decision

`ready-issues` (and so `/spawn_unblocked`) skips an issue unless it carries `ready` and the most recent
`labeled ready` event in its events was made by BryceARich (`ReadyIssues::MAINTAINER`). `--all` says
which check failed. Events are fetched only for issues that carry the label.

## Alternatives considered

- **The label alone.** One less API call per issue, but the bot account could approve its own work.
- **A GitHub ruleset or Action that removes `ready` added by anyone else.** Enforced on GitHub's side,
  but more moving parts for one maintainer, and the script still has to trust the label.
- **The project board's status.** The board can't be read with every token (cloud sessions can't use
  GraphQL), and its history doesn't record who moved a card.

## Consequences

- Every new ticket waits for the maintainer to label it, even when unblocked.
- One extra `gh api` call per labeled issue.
- If the maintainer's login changes, update `MAINTAINER`. If the label is removed and re-added, the
  latest adder counts.
- Edits to the title or body after the label is added aren't re-checked; the maintainer re-reads an
  issue's history before labeling, and a follow-up may tighten this.
