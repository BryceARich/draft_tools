### Changed

- ADR 0051 records where the board still trails the real picks in the late rounds (all teams and the maintainer's own team): a likely explanation is players projected high who barely play, not position. It also tests whether the early lead explains the gap: copying the real early picks did not close it in the real room, the gap sits wholly in 2025-26 and is absent in the same room, so the cause is open. `script/late_gap_matched.rb` reproduces the test. ADR 0056 now says the mover option lives in the open draft PR 70, not in the code on main (#51).
