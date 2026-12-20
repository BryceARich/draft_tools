# 0021. Hold back `proposed` issues until the maintainer removes the label

- **Status:** Proposed
- **Date:** 2026-12-20
- **Issue:** #21

## Context

`/spawn_unblocked` starts every issue whose blockers have closed. The maintainer wants to stay the
gate on what gets built, but approves tickets in conversation, when he agrees to their creation, and
doesn't want a second manual pass over the issue list. Claude also files follow-ups on its own, which
he hasn't agreed to. Claude works as BryceAIRich, a collaborator that can add and remove labels, so a
label alone doesn't show who approved the work.

## Decision

- Tickets the maintainer agrees to in conversation are filed without `proposed` and start once their
  blockers close.
- Anything else Claude files carries `proposed`. `ready-issues` (and so `/spawn_unblocked`) skips an
  issue while it carries `proposed`, and skips one that had it unless the latest `proposed` event in
  its events is a removal by BryceARich (`ReadyIssues::MAINTAINER`). `--all` says which check failed.
- When a follow-up contradicts an approved ticket, Claude adds `proposed` to that ticket, which holds
  it until the maintainer removes the label again.

## Alternatives considered

- **A `ready` label the maintainer adds, checked in the events.** Proves he approved each ticket, but
  it's a second checkpoint after he has already agreed in conversation, and means re-reading every
  ticket. This PR's first version did this; the maintainer turned it down.
- **The `proposed` label alone.** No events call, but the bot account could remove it and approve its
  own follow-up.
- **A GitHub ruleset or Action that re-adds `proposed` when anyone else removes it.** Enforced on
  GitHub's side, but more moving parts for one maintainer.

## Consequences

- No extra step for tickets agreed in conversation. That rests on Claude following `CLAUDE.md` and
  labeling everything else `proposed`; the script can't tell an agreed ticket from an unlabeled one.
- One extra `gh api` call per open issue without `proposed`, to check whether it ever had it.
- If the maintainer's login changes, update `MAINTAINER`. If `proposed` is re-added and removed again,
  the latest removal counts.
