# 0046. The live draft board runs from a saved snapshot

- **Status:** Proposed
- **Date:** 2026-12-21
- **Issue:** #7

## Context

C2-06 asks for a board to use during the 2027 drafts: mark picks as they happen, see the best
available and the best for each open slot, and run a full mock draft offline. `sports_ingest`'s
snapshot export and offline mode (M7-01, M7-02) aren't built, and the board has to work on draft day
even if ESPN is slow or down.

## Decision

- **A snapshot is plain data saved outside the repo.** `DraftSnapshot` holds the value board
  ([C2-14](0022-draft-review-by-season.md) as in the backtest), each player's slots, the league's roster
  slots and the teams in round-one order. It has no cookies. `bin/snapshot GAME LEAGUE_ID` builds it from
  ESPN once, with the same board the backtest uses, and writes it to `DRAFT_TOOLS_DIR` (default
  `~/.draft_tools`). `DraftSnapshot#save` refuses a folder inside a git working tree, because a board is
  derived from licensed data.
- **The board is `LiveDraft`, pure logic over a snapshot.** A snake order, picks by hand or by a strategy
  for the other teams (`best_overall` by blended points, or `ours`, the board for needs), undo, and
  best-for-open-slots by the same slot rule as the backtest (positions before flex slots).
- **Progress is saved after every pick** next to the snapshot, so a restart or a crash doesn't lose a draft.
- **`bin/server --offline`** lists only the leagues with a saved snapshot and makes no ESPN calls;
  the review and backtest pages are not available there.
- **Page actions are `POST`s** and refuse a request from another site, since the app is on localhost.

## Alternatives considered

- **Wait for M7-01 and M7-02 in `sports_ingest`.** Right in the long run, but it would block the 2027
  drafts. `DraftSnapshot` is the consumer side of that: when the library's snapshot lands, `bin/snapshot`
  can read it instead of building the board itself.
- **Fetch live from ESPN during the draft.** Needs the network at the worst time, and a draft's own
  data is ESPN's, not ours to poll.
- **A CLI instead of a page.** Searching a player pool while a clock runs is faster with the page.

## Consequences

- A snapshot is taken at one time: injuries or news after it aren't in the board until it is taken again
  (`bin/snapshot` overwrites; progress is kept).
- The draft order is the settings' team order, snaked. A league that sets its order another way, or runs
  a draft that isn't a snake, doesn't match until that is added; the page lets you mark any player for the
  team on the clock, so a real draft can still follow along only if the order matches.
- Keepers are supported in the data (`keepers`) but `bin/snapshot` doesn't read them yet.
- The slot-need rule is the one in `Backtest#open_slots`, copied rather than shared so PRs don't conflict;
  a later change can merge them.
