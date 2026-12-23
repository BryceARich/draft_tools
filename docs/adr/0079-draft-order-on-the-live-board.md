# 0079. Use ESPN's draft order on the live board, refreshable, and shuffle it for mocks

- **Status:** Proposed
- **Date:** 2026-12-22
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
  `:espn` or `:randomized`) and when (`order_at`). It also keeps the last order ESPN gave (`espn_order`) and what
  the last ask came to (`order_read`: `:ok`, `:none` when ESPN had no usable order, `:failed` when it couldn't be
  read, `:unknown` for a snapshot saved before this existed) with its time (`order_read_at`). `LiveDraft` snakes
  from the order in use. A snapshot without one uses the team list's order, as before, and old saved snapshots
  still load.
- `DraftOrder` reads `pickOrder` from ESPN's `mSettings` view, and accepts it only if it lists every team once.
  `ReviewSource#snapshot` reads it with the snapshot (past the library's cache). The banner says which of the four
  cases applies, so "ESPN had none" is not shown for a read that failed or was never made.
- **Refresh order** re-reads only the order, waits for ESPN's answer, saves the new snapshot and replays the
  picks made so far, in the same player order, onto the new order. The teams they belong to can change, and
  the notice says so; with picks made the button asks first. It is hidden offline and disabled in the demo.
- **Randomize order** shuffles the teams for a mock, only before the first pick. ESPN's order stays saved beside
  the shuffle, and **Use ESPN's order** brings it back with no network call, so it works offline too. A mock's
  shuffle survives a data refresh. A shuffle over an ESPN order asks first.
- **The newest read of ESPN's order wins.** A data refresh that began before a Refresh order and finished after it
  does not put the older order back; a refresh in which ESPN had none or couldn't be read keeps the earlier ESPN
  order and says the order was not refreshed.
- A failed save (a full disk) shows a message on the board: the order buttons save before changing anything, so
  nothing changes; for the other buttons the message says the change was made but not saved.
- A banner always says which order is in use and when it was read. For football it also says: "For football, ESPN's order matched the real first round in the two league-seasons checked after their drafts; what it holds before the draw is unchecked."
- A Refresh order that finds no order, or can't read it, is noted on the board too, so the banner doesn't keep
  saying the order was never asked for.

## Alternatives considered

- **Read the order from the draft's picks (`mDraftDetail`).** That is what the gem's `Drafts` reader gives
  after a draft, but it requires a `playerId` on every pick, which a draft not yet held may not have, and the
  settings list is the order ESPN itself draws.
- **Report a pick made by a team out of turn, as the ticket suggested.** The board saves picks as player IDs,
  not as team and player, so it cannot tell which team made a real pick. Replaying by player and saying the
  order changed is what it can do honestly; recording the team with each pick is #99.
- **Add the order to the `sports_ingest` models.** The right home, but it waits on a consumer request, now filed
  as BryceARich/sports_ingest#171. `DraftOrder` reads the gem's raw `league` payload until then.
- **Keep the draft's start time and `orderType`.** Read at first, then dropped: nothing showed them.

## Consequences

- On draft day: press Refresh order once ESPN has drawn the order, and the clock follows it. Checking it against
  the league's draft page is #100.
- Checked after the fact: on both hockey leagues and on two football league-seasons `pickOrder` matched the real
  round one. A third football league-season could not be read at all: ESPN answered HTTP 401 for it (the
  account has no access to that league-season), which the board shows as "couldn't be read". **Not checked:**
  what `pickOrder` holds before the draw, for either game.
- A shuffle is a mock-only feature; it never talks to ESPN.
- If ESPN's pre-draft `pickOrder` turns out to be a placeholder, the banner still reads "from ESPN"; #100 records
  what it holds and fixes the wording.
- The football order has less evidence than hockey's (two league-seasons).
