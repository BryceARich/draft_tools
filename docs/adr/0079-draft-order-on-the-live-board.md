# 0079. Use ESPN's draft order on the live board, refreshable, and shuffle it for mocks

- **Status:** Proposed
- **Date:** 2026-12-23
- **Issue:** #79

## Context

The live board assumed the league's team list is the draft order, snaked ([ADR 0007](0007-live-draft-board.md)).
On the maintainer's past leagues that was wrong in all 10 league-seasons checked: round 1's real order
differed from the team list, though round 2 does reverse round 1. ESPN randomizes the order shortly before
the draft, so "who is on the clock" would be wrong on draft day.

ESPN keeps the round-one order in a league's draft settings: `settings.draftSettings.pickOrder`, a list of
team IDs, beside `orderType` and the draft `date`. Checked on both of the maintainer's hockey leagues, after
their drafts: it matched the real round one. **Not yet checked:** what it holds before the order is drawn
(the team list's order, an earlier draw, or nothing). The maintainer expects it only about an hour before the
draft, so the board never trusts it silently.

## Decision

- `DraftSnapshot` carries the round-one order (`draft_order`), where it came from (`order_source`: `:team_list`,
  `:espn` or `:randomized`) and when (`order_at`). `LiveDraft` snakes from it. A snapshot without one uses the
  team list's order, as before, and old saved snapshots still load.
- `DraftOrder` reads `pickOrder` from ESPN's `mSettings` view, and accepts it only if it lists every team once.
  `ReviewSource#snapshot` reads it with the snapshot (past the library's cache); if ESPN has none, or can't be
  asked, the board says it is using the team list.
- **Refresh order** re-reads only the order, waits for ESPN's answer, saves the new snapshot and replays the
  picks made so far, in the same player order, onto the new order. The teams they belong to can change, and
  the notice says so. It is hidden offline and disabled in the demo.
- **Randomize order** shuffles the teams for a mock, only before the first pick (a shuffle under picks would
  move them to other teams). A mock's shuffle survives a data refresh.
- A banner always says which order is in use, and when it was read.

## Alternatives considered

- **Read the order from the draft's picks (`mDraftDetail`).** That is what the gem's `Drafts` reader gives
  after a draft, but it requires a `playerId` on every pick, which a draft not yet held may not have, and the
  settings list is the order ESPN itself draws.
- **Report a pick made by a team out of turn, as the ticket suggested.** The board saves picks as player IDs,
  not as team and player, so it cannot tell which team made a real pick. Replaying by player and saying the
  order changed is what it can do honestly; recording the team with each pick is a possible follow-up.
- **Add the order to the `sports_ingest` models.** The right home, but it waits on a consumer request;
  `DraftOrder` reads the gem's raw `league` payload for now and can switch over.

## Consequences

- On draft day: press Refresh order once ESPN has drawn the order, and the clock follows it.
- A shuffle is a mock-only feature; it never talks to ESPN.
- If ESPN's pre-draft `pickOrder` turns out to be a placeholder, the banner still reads "from ESPN", so check
  it against the league's draft page. Record what it holds before a draft here once seen.
