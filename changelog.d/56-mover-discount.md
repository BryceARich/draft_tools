### Added

- `ValueBoard.new(mover_discount:)` takes points off a player who changed NHL team since the season before, by position group, and `ReviewSource.new(board_options:)` passes it to the backtest's board. Off by default: on the maintainer's past drafts the half-size discount did not raise the real-room pick total in both periods, so it stays an option (ADR 0056, #56).
