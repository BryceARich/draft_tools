# 0020. Serve the app as a server-rendered Roda page on localhost

- **Status:** Accepted
- **Date:** 2026-12-20
- **Issue:** #20

## Context

C2-10 starts the first thing in this repo a person runs: a local web page that lists the ESPN
leagues for whoever's cookies are set and switches between them. Later pages (the 2025-26 draft
review in C2-11, best available in C2-12, in-season views after C2) slot in under the selected
league. The choice made here is the one they all inherit.

What matters:

- **One user, one machine.** It runs on the user's laptop, reads their cookies from the environment,
  and is never deployed. No accounts, no database, no concurrent users.
- **Ruby all the way down.** Every input comes from `sports_ingest` and the `DraftTools` classes, which
  are Ruby. The page mostly renders tables those classes already compute.
- **Pages nest under a league.** Almost every later page lives at `/leagues/:game/:league_id/...` and
  needs the same league loaded first.
- **The maintainer knows Roda**, and reviews the decisions and, when he wants, the diff.
- **A clean machine gets it running** from `docs/SETUP.md` (carried over from #6 and #1), so the
  fewer tools to install, the better. There is no Node toolchain today.
- **Specs run offline** (CLAUDE.md), and every page change is also clicked through in a browser in
  demo mode, with screenshots going into the public PR.
- **Nothing league-specific in git.** League IDs, names and sizes come from ESPN at run time; demo
  data is invented.
- **Secrets stay secret.** `espn_s2` and `SWID` never reach the page, logs or errors.
  `SportsIngest::ESPN::Read::Leagues` already redacts the SWID from what it raises.

## Decision

We will build the app with **Roda**, rendering HTML on the server with ERB through its `render`
plugin, served by **Puma** on `127.0.0.1` only. No JavaScript framework and no asset build; plain CSS
in one file, and a little inline JavaScript only if a page later needs it.

- **Layout.** `lib/draft_tools/web/app.rb` is the Roda app; templates live in
  `lib/draft_tools/web/views/`. `bin/server` starts it (`--demo` for demo mode, `--port`, default
  9292). The app takes its league source as an argument, so specs and demo mode swap it out.
- **Routing tree.** `r.on "leagues", String, Integer` loads the league once, and every page under it
  (the league's own page now, `draft-review` in C2-11) is a branch that already has it. An unknown
  league is a 404 page in one place.
- **League source.** A small `DraftTools::Web::LeagueSource` wraps
  `SportsIngest::ESPN::Read::Leagues` for hockey and football. A `DemoLeagueSource` reads invented
  leagues from a fixture JSON file in the repo. Both answer the same two calls (list leagues, find
  one), so pages never know which they have.
- **URLs carry the selection.** `/` lists the leagues by sport; `/leagues/:game/:league_id` shows the
  selected one. The switcher is a nav on every league page. No session or cookie of our own holds
  the selection, so a URL is bookmarkable and a reload is safe.
- **Errors are pages.** `SportsIngest::AuthError` (cookies missing or expired) renders a message that
  says which cookie, and points at step 1 of the runbook in `docs/RESUME.md`. Other
  `SportsIngest::Error`s render "ESPN couldn't be reached or changed shape", with the error class
  only. The `error_handler` plugin keeps stack traces off the page in every mode. Each sport fails on
  its own: an error reading football still lists hockey.
- **Escaping.** The `render` plugin runs with `escape: true`, so ESPN's league and team names can't
  inject markup.
- **Specs** use `rack-test` against the app with a fake source, so they run offline and fast. The
  browser click-through is a review step, not a spec: start `bin/server --demo`, drive a real browser,
  and put the steps and screenshots in the PR.

## Alternatives considered

- **Sinatra.** The most common small Ruby framework, so the most examples and answers, and close to
  Roda in every way that matters here. The runner-up. Roda won on the maintainer knowing it and on
  its routing tree, which loads the league once for every nested page where Sinatra repeats it per
  route or in a `before` filter.
- **Rails.** Everything a large app needs (generators, ActiveRecord, an asset pipeline), none of
  which this one-user, no-database page uses. It adds the most to install and learn, and most of its
  files would be unused scaffolding.
- **Rack plus ERB by hand, or the standard library's socket server** (as `nhl_scoreboard`'s preview
  server does). No framework to learn, but we'd write routing, params, escaping and error handling
  ourselves, and that grows with every page C2-11 to C2-14 adds.
- **A JavaScript front end (React or similar) over a small Ruby JSON API.** Richer interaction for the
  live draft board (C2-06), but it brings Node, a build step and a second language into setup and CI,
  and two layers to test. If C2-06 needs live updates, a little inline JavaScript on these pages
  should cover it; revisit in that ticket if not.
- **WEBrick instead of Puma.** Pure Ruby, so nothing compiles on install. Puma is the default Rack
  server, is maintained more actively, and `xcode-select --install` is already in setup for the
  compiler.
- **A CLI or static HTML report.** The plan chose a page over a CLI, and a static file can't switch
  leagues with fresh ESPN reads without a re-run.

## Consequences

- New gems: `roda`, `tilt` and `erubi` (ERB with escaping), `puma` and `rackup` at runtime; `rack-test` for specs.
  `bin/setup` and CI install them with the rest.
- Roda loads only the plugins we name, so each one (`render`, `error_handler`, `not_found`, …) is a
  line in `app.rb` and the place to look when behaviour surprises.
- `Gemfile.lock` moves `sports_ingest` forward to a `main` that has `ESPN::Read::Leagues` (M4-11);
  the locked revision predates it.
- The server has no authentication, binds to `127.0.0.1`, and refuses any `Host` but `127.0.0.1`,
  `localhost` or `[::1]`, so a web page can't reach it through DNS rebinding. Binding to another address would need
  its own decision, since the page shows the user's league data.
- Every later page is a branch plus an ERB view under `/leagues/:game/:league_id`, with a rack-test
  spec and a demo-mode click-through. CLAUDE.md and SETUP.md gain `bin/server`.
- The demo fixture is invented data in the real shape `Leagues#fetch` returns. When that shape
  changes in `sports_ingest`, the fixture changes with it.
