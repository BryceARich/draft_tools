# Architecture decision records

Each file records one decision that had real alternatives. Copy
[`0000-template.md`](0000-template.md) to `NNNN-slug.md`, numbered after the issue. Start as
**Proposed**; change to **Accepted** when the maintainer approves it. Never rewrite an accepted decision: supersede it.

| # | Decision | Status |
|---|---|---|
| [0001](0001-scaffold-and-licensed-data-guard.md) | Mirror the library's docs layout and copy its licensed-data guard | Accepted |
| [0002](0002-scoring-rules-json-and-gem-dependency.md) | Key scoring rules by ESPN abbreviation; depend on the gem from GitHub | Accepted |
| [0003](0003-rescore-history.md) | Rescore history from raw stat lines; hockey stats from the NHL | Accepted |
| [0004](0004-projection-blend.md) | Blend projection and history as a renormalised weighted average | Accepted |
| [0019](0019-espn-2025-26-projections-are-preseason.md) | Use ESPN's 2025-26 projections as the backtest's preseason input | Proposed |
| [0021](0021-proposed-gate-from-label-events.md) | Hold back `proposed` issues until the maintainer removes the label | Proposed |
