### Changed

- When another team's replayed strategy takes a team's real pick, the backtest has that team take our board's best player for a slot it needs (`displaced: :board`) instead of the earliest drafted player left, which cascaded through its later picks; the page also shows the real picks and our board in the same room, every other team using our board (ADR 0051 in PR 52, #51).
