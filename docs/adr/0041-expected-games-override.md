# 0041. Let the maintainer set expected games for a player injured last season

- **Status:** Accepted
- **Date:** 2026-12-21
- **Issue:** #41

## Context

A player hurt last season has a short history line. The blend ([ADR 0004](0004-projection-blend.md))
uses that line as is, and the board only flags it ([ADR 0005](0005-value-over-replacement.md)), so a
star who missed 40 games is discounted. The maintainer wants to say, per player, whether to expect
a full season, a partial one or none.

## Decision

- **Three settings per player:** `full`, `partial` with a games number, or `none`. Everyone else is
  untouched.
- **Where it is saved:** a local JSON file outside the repo (path from an environment variable, like
  the snapshots), keyed by ESPN player ID and season, holding only the setting and games number. No
  league IDs, team names or settings. A missing file means no overrides.
- **How it changes the number:** it applies to the *last* season's component only, before the blend.
  - `full`: that season's points are rescaled to a full season (points / games played x season games).
  - `partial N`: rescaled to N games.
  - `none`: that component is dropped, so the player is blended from the other seasons and the projection.
  The projection component is never touched.
- **How it shows:** the board row says "set to full", "set to N games" or "set to none" beside the
  missed-games flag, and the flag stays. Nothing is applied without showing.
- **Entering it:** by editing the file for now; an in-app form is a later ticket.

## Alternatives considered

- **Adjust automatically from injury news.** Needs a news source and dated snapshots; the maintainer
  prefers to judge it himself.
- **Scale every short season to full.** Wrong for players who really are lower-volume.
- **Override the final projected points directly.** Simpler, but hides why, and ignores the games
  number the maintainer is thinking in.

## Consequences

- Rescaling a very short season (a few games) is noisy; the form should show the resulting points
  before saving. A minimum-games guard is left for the maintainer to choose.
- Overrides are per season, so they don't carry into next year by accident.
- **Older injuries and the projection.** A choice is keyed by season, so it works for any season the
  blend weights, such as an injury two seasons back (set that season, and last season too if the
  return was slow). ESPN's preseason projection already carries a projected games number, so it is
  never rescaled; the setting only keeps a weak history from dragging down a player returning from a
  long injury.
