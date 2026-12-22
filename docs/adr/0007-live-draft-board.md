# 0007. The live draft board runs from a saved snapshot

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
  ([the backtest's board](0024-backtest-simulation.md)), each player's slots, the league's roster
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
- **The draft order is the settings' team order, snaked, and that is wrong for a real draft.** On the
  maintainer's past leagues, round 1's real order differed from the team list in all 10 league-seasons checked
  (round 2 did reverse round 1, so the snake itself is right). ESPN randomizes the order shortly before the
  draft. Until the real order is read (and refreshable, and randomizable for a mock), "on the clock" is only
  right by chance; the page still lets you mark any player for the team on the clock. Filed as #79.
- Progress is saved by writing a whole file and renaming it. A progress file that can't be read is set aside
  (kept, with `.damaged-<time>` added) and the board says the draft started over.
- The board always shows the current season's draft; a league is listed offline only with a current-season
  snapshot.
- **The live board does not enforce the league's position limits.** [ADR 0051](0051-bench-and-goalie-valuation.md)
  item 1 (Accepted) makes the backtest skip a player whose position is at its limit; the board departs from
  that rule for now. This covers the best-available list, the best-for-open-slots list, and the automatic picks
  ("Run to my turn" and its other-team picks in a mock), so a mock opponent can exceed a limit such as the
  goalie limit and a suggestion can name a player the roster has no room for. On a real draft the maintainer
  picks by hand and decides pick by pick. Filed as #81.
- Keepers are supported in the data (`keepers`) but `bin/snapshot` doesn't read them yet.
- The slot-need rule is the one in `Backtest#open_slots`, copied rather than shared so PRs don't conflict;
  a later change can merge them.
