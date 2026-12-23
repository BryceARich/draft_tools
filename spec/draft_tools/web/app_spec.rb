# frozen_string_literal: true

require "rack/test"
require "tmpdir"
require_relative "../../../lib/draft_tools/web"

RSpec.describe DraftTools::Web::App do
  include Rack::Test::Methods

  # Answers like a LeagueSource from a Hash; a game mapped to an exception raises it.
  let(:fake_source_class) do
    Class.new(DraftTools::Web::LeagueSource) do
      attr_reader :seasons

      def initialize(by_game)
        @by_game = by_game
        @seasons = []
        super(reader: nil)
      end

      def leagues(game, season:)
        @seasons << [game, season]
        value = @by_game.fetch(game, [])
        raise value if value.is_a?(Exception)

        value
      end
    end
  end

  let(:leagues) do
    {
      hockey: [{league_id: 11, name: "Ice Pals", size: 10}, {league_id: 12, name: "Rink Rats", size: 12}],
      football: [{league_id: 21, name: "Sunday Crew", size: 8}]
    }
  end
  let(:source) { fake_source_class.new(leagues) }
  let(:today) { Date.new(2026, 12, 20) }
  let(:reviews) { DraftTools::Web::DemoReviewSource.new }
  let(:app) { described_class.build(source: source, reviews: reviews, today: -> { today }).freeze.app }
  let(:config) { instance_double(SportsIngest::Configuration, espn_s2: "s2", espn_swid: "{swid}") }

  before { allow(SportsIngest).to receive(:configuration).and_return(config) }

  # The app answers only to local Host names.
  def build_rack_test_session(_name)
    Rack::Test::Session.new(app, "127.0.0.1")
  end

  def page
    last_response.body
  end

  describe "the league list" do
    it "lists each game's leagues with their size, hockey first" do
      get "/"
      expect(last_response.status).to eq(200)
      expect(page).to include("Ice Pals", "Rink Rats", "Sunday Crew", "8 teams")
      expect(page.index("Hockey")).to be < page.index("Football")
      expect(page).to include('href="/leagues/hockey/12"')
    end

    it "reads the current season of each game" do
      get "/"
      expect(source.seasons).to contain_exactly([:hockey, 2027], [:football, 2026])
    end

    it "reads ?season= instead, and keeps it on the league links" do
      get "/", season: "2026"
      expect(source.seasons).to contain_exactly([:hockey, 2026], [:football, 2026])
      expect(page).to include('href="/leagues/hockey/11?season=2026"')
    end

    it "reads ?hockey_season= for hockey only and keeps it on that game's league links" do
      get "/", hockey_season: "2025"
      expect(source.seasons).to contain_exactly([:hockey, 2025], [:football, 2026])
      expect(page).to include('href="/leagues/hockey/11?hockey_season=2025"')
      expect(page).not_to match(%r{/leagues/football/\d+\?})
    end

    it "reads ?football_season= for football only" do
      get "/", football_season: "2024"
      expect(source.seasons).to contain_exactly([:hockey, 2027], [:football, 2024])
    end

    it "links every season from the current one back to 2018 for each game, keeping the other game's pick" do
      get "/", hockey_season: "2025"
      %w[2017-18 2018-19 2023-24 2024-25 2025-26 2026-27].each { |label| expect(page).to include(label) }
      expect(page).not_to include("2016-17")
      expect(page).to include('href="/?hockey_season=2026"')
      expect(page).to include('aria-current="page">2024-25')
    end

    it "keeps one game's pick in the other game's season links" do
      get "/", hockey_season: "2025", football_season: "2024"
      expect(page).to include('href="/?hockey_season=2025&amp;football_season=2023"')
      expect(page).to include('href="/?hockey_season=2026&amp;football_season=2024"')
    end

    it "carries a game's season picked on the list to its league page, review and backtest links" do
      get "/leagues/hockey/11", hockey_season: "2025"
      expect(page).to include("/leagues/hockey/11/draft-review?season=2025", "/leagues/hockey/11/backtest?season=2025")
    end

    it "shows a season outside the choices as the selected one" do
      get "/", football_season: "2010"
      expect(page).to include('aria-current="page">2010')
    end

    it "ignores a game season that isn't a year" do
      get "/", hockey_season: "<script>"
      expect(source.seasons).to include([:hockey, 2027])
    end

    it "ignores a ?season= that isn't a year" do
      get "/", season: "<script>"
      expect(source.seasons).to include([:hockey, 2027])
    end

    it "says so when a game has no leagues" do
      leagues[:football] = []
      get "/"
      expect(page).to include("No football leagues on this account for 2026.")
    end

    it "escapes league names" do
      leagues[:hockey] = [{league_id: 11, name: "<b>Bold</b>", size: 10}]
      get "/"
      expect(page).to include("&lt;b&gt;Bold&lt;/b&gt;")
      expect(page).not_to include("<b>Bold</b>")
    end

    it "has no demo banner" do
      get "/"
      expect(page).not_to include("Demo data")
    end
  end

  describe "a league page" do
    it "shows the selected league's name and size, with the switcher" do
      get "/leagues/hockey/12"
      expect(last_response.status).to eq(200)
      expect(page).to include("<h1>Rink Rats</h1>", "<dd>12</dd>", "Hockey · season 2027")
      expect(page).to include('href="/leagues/hockey/12" aria-current="page"')
      expect(page).to include('href="/leagues/football/21"')
    end

    it "is a 404 page for a league the account isn't in" do
      get "/leagues/hockey/99"
      expect(last_response.status).to eq(404)
      expect(page).to include("isn&#39;t in Hockey league 99 for season 2027")
    end

    it "is a 404 page for an unknown game" do
      get "/leagues/curling/11"
      expect(last_response.status).to eq(404)
      expect(page).to include("no game called curling")
    end

    it "is a 404 page for a path that isn't a route" do
      get "/leagues/hockey/not-a-number"
      expect(last_response.status).to eq(404)
      expect(page).to include("There&#39;s no such page.")
    end
  end

  describe "ESPN errors" do
    let(:auth_error) { SportsIngest::AuthError.new("ESPN said no to {swid}", source: :espn) }

    it "names the missing cookie and points at the runbook, without any value" do
      allow(config).to receive(:espn_swid).and_return(nil)
      leagues[:hockey] = auth_error
      get "/"
      expect(page).to include("<code>SPORTS_INGEST_ESPN_SWID</code> isn&#39;t set", "step 1", "docs/RESUME.md")
      expect(page).not_to include("SPORTS_INGEST_ESPN_S2</code>")
      expect(page).not_to include("swid}", "s2\"")
    end

    it "says the cookies have probably expired when both are set" do
      leagues[:hockey] = auth_error
      get "/"
      expect(page).to include("ESPN didn't accept your cookies")
      expect(page).not_to include("ESPN said no", "{swid}")
    end

    it "still lists the other game when one fails" do
      leagues[:football] = SportsIngest::HTTPError.new("boom", status: 503, url: "https://x", source: :espn)
      get "/"
      expect(last_response.status).to eq(200)
      expect(page).to include("Ice Pals", "ESPN couldn't be reached")
      expect(page).not_to include("boom")
    end

    it "renders an auth error on a league page as a 401 page" do
      leagues[:hockey] = auth_error
      get "/leagues/hockey/11"
      expect(last_response.status).to eq(401)
      expect(page).to include("ESPN didn't accept your cookies")
    end

    it "renders another ESPN error on a league page as a 502 page" do
      leagues[:hockey] = SportsIngest::SourceChangedError.new("shape", source: :espn)
      get "/leagues/hockey/11"
      expect(last_response.status).to eq(502)
      expect(page).to include("ESPN couldn't be reached")
    end

    it "shows no stack trace or message for an unexpected error" do
      leagues[:hockey] = RuntimeError.new("secret detail")
      expect { get "/" }.to output(/RuntimeError/).to_stderr
      expect(last_response.status).to eq(500)
      expect(page).to include("Something went wrong")
      expect(page).not_to include("secret detail", "app.rb")
    end
  end

  describe "demo mode" do
    let(:source) { DraftTools::Web::DemoLeagueSource.new }

    it "lists the invented leagues under a demo banner" do
      get "/"
      expect(page).to include("Demo data", "Demo Puck League", "Demo Gridiron League")
    end

    it "opens an invented league" do
      get "/leagues/football/2001"
      expect(last_response.status).to eq(200)
      expect(page).to include("<h1>Demo Gridiron League</h1>", "Demo data")
    end
  end

  describe "the draft review" do
    it "says plainly when the league isn't scored by points" do
      allow(reviews).to receive(:review).and_raise(DraftTools::ScoringRules::UnsupportedFormat, "H2H_CATEGORY")
      get "/leagues/hockey/11/draft-review"
      expect(last_response.status).to eq(422)
      expect(last_response.body).to include("isn&#39;t scored by points").or include("isn't scored by points")
    end

    let(:path) { "/leagues/hockey/11/draft-review" }

    it "is linked from a league's page, hockey or football" do
      get "/leagues/hockey/11"
      expect(page).to include('href="/leagues/hockey/11/draft-review"')
      get "/leagues/football/21"
      expect(page).to include('href="/leagues/football/21/draft-review"', "/leagues/football/21/backtest")
    end

    it "opens on the last completed season, every pick in draft order" do
      get path
      expect(last_response.status).to eq(200)
      expect(page).to include("Draft review", "2025-26", "Scored under this league's 2025-26 rules")
      expect(page.scan(%r{<tr( class="mine")?>}).size).to eq(32) # the header row and 31 picks
      expect(page).to include("Keeper", "Missed time", "Role up", "ESPN player #9999")
    end

    it "links one click to the current season and the three before it, and earlier and later" do
      get path
      %w[2024 2025 2026 2027].each { |season| expect(page).to include("#{path}?season=#{season}") }
      expect(page).to include("2026-27 (current)", 'rel="prev"', 'rel="next"')
      expect(page).to include(%(href="#{path}?season=2026" aria-current="page"))
    end

    it "shows the current season as in progress, with nobody flagged and no later link" do
      get path, season: "2027"
      expect(page).to include("Season in progress: points to date")
      expect(page).not_to include("Missed time", 'rel="next"')
    end

    it "treats a season after the current one as the current one" do
      get path, season: "2030"
      expect(page).to include("Season in progress")
    end

    it "says so for a season the league has no draft for" do
      get path, season: "2023"
      expect(last_response.status).to eq(200)
      expect(page).to include("No history for this season")
      expect(page).to include('<strong aria-current="page">2022-23</strong>')
    end

    it "marks the user's picks and filters to them, keeping the season" do
      get path
      expect(page).to include('class="mine"', "You", "#{path}?season=2026&amp;team=mine")
      get path, season: "2026", team: "mine"
      expect(page.scan('<tr class="mine">').size).to eq(page.scan(%r{<tr( class="mine")?>}).size - 1)
      expect(page).to include("#{path}?season=2025&amp;team=mine")
    end

    it "says when the user's team isn't in the league that season" do
      review = DraftTools::DraftReview.new(draft: SportsIngest::ESPN::Read::Draft.new(season: 2026, drafted: true,
        in_progress: false, picks: []), teams: [], seasons: [])
      allow(reviews).to receive(:review).and_return(review)
      get path
      expect(page).to include("Your team wasn't found")
    end

    it "says when the draft hasn't happened" do
      review = DraftTools::DraftReview.new(draft: SportsIngest::ESPN::Read::Draft.new(season: 2027, drafted: false,
        in_progress: false, picks: []), teams: [], seasons: [])
      allow(reviews).to receive(:review).and_return(review)
      get path, season: "2027"
      expect(page).to include("draft hasn't been completed")
    end

    it "escapes team and player names" do
      review = DraftTools::DraftReview.new(
        draft: SportsIngest::ESPN::Read::Draft.new(season: 2026, drafted: true, in_progress: false, picks: [
          SportsIngest::ESPN::Read::DraftPick.new(overall_pick: 1, round: 1, round_pick: 1, team_id: 1, player_id: 1,
            keeper: false)
        ]),
        teams: [{id: 1, name: "<b>Team</b>", owners: ["<i>A</i>"]}], seasons: [],
        players: {1 => {name: "<script>x</script>", position: "C"}}
      )
      allow(reviews).to receive(:review).and_return(review)
      get path
      expect(page).to include("&lt;b&gt;Team&lt;/b&gt;", "&lt;script&gt;x&lt;/script&gt;")
      expect(page).not_to include("<script>x", "<b>Team")
    end

    it "renders an ESPN auth error as a 401 page" do
      allow(reviews).to receive(:review).and_raise(SportsIngest::AuthError.new("rejected", source: :espn))
      get path
      expect(last_response.status).to eq(401)
    end

    it "opens a football league's review on the last completed season, named by its start year" do
      get "/leagues/football/21/draft-review"
      expect(last_response.status).to eq(200)
      expect(page).to include("Draft review", "2025", "Scored under this league's 2025 rules")
      expect(page).not_to include("2025-26")
    end

    it "finds a league the account's list has only for the current season" do
      past_only = fake_source_class.new(leagues)
      allow(past_only).to receive(:leagues).and_wrap_original do |original, game, season:|
        (season == 2026) ? [] : original.call(game, season: season)
      end
      app = described_class.build(source: past_only, reviews: reviews, today: -> { today }).freeze.app
      session = Rack::Test::Session.new(app, "127.0.0.1")
      session.get(path, season: "2026")
      expect(session.last_response.status).to eq(200)
      expect(session.last_response.body).to include("Scored under this league's 2025-26 rules")
    end
  end

  it "refuses a Host that isn't local" do
    get "http://attacker.example:9292/"
    expect(last_response.status).to eq(403)
    expect(page).not_to include("Ice Pals")
  end

  it "answers to localhost" do
    get "http://localhost:9292/"
    expect(last_response.status).to eq(200)
  end

  it "serves the stylesheet" do
    get "/app.css"
    expect(last_response.status).to eq(200)
    expect(last_response.content_type).to start_with("text/css")
  end
end

RSpec.describe DraftTools::Web::App, "backtest page" do
  include Rack::Test::Methods

  let(:source) { DraftTools::Web::DemoLeagueSource.new }
  let(:reviews) { DraftTools::Web::DemoReviewSource.new }
  let(:app) { described_class.build(source: source, reviews: reviews, today: -> { Date.new(2026, 12, 20) }).freeze.app }
  let(:league_id) { source.leagues(:hockey, season: 2026).first.fetch(:league_id) }

  # The app answers only to local Host names.
  def build_rack_test_session(_name)
    Rack::Test::Session.new(app, "127.0.0.1")
  end

  it "shows the league summary and every real pick in demo mode" do
    get "/leagues/hockey/#{league_id}/backtest"
    expect(last_response.status).to eq(200)
    expect(last_response.body).to include("Backtest", "Actual picks", "Our board, for slots still needed",
      "Best for each open slot", "Talo Venrick")
  end

  it "leaves the best lineup off a hockey backtest, which is judged on the pick total" do
    get "/leagues/hockey/#{league_id}/backtest"
    expect(last_response.body).not_to include("Best lineup")
  end

  it "shows the best lineup on a football demo backtest" do
    football_id = source.leagues(:football, season: 2025).first.fetch(:league_id)
    get "/leagues/football/#{football_id}/backtest?season=2025"
    expect(last_response.status).to eq(200)
    expect(last_response.body).to include("Best lineup")
  end

  it "scores every figure of a football backtest by best lineup and says why league points fall" do
    football_id = source.leagues(:football, season: 2025).first.fetch(:league_id)
    get "/leagues/football/#{football_id}/backtest?season=2025"
    body = last_response.body
    expect(body).to include("league points fall by design", "teams on best lineup", "(best lineup)", "instead (best lineup)",
      "scores each team by <strong>best lineup</strong>")
    expect(body).not_to include("pick total")
  end

  it "scores a hockey backtest by pick total throughout" do
    get "/leagues/hockey/#{league_id}/backtest"
    expect(last_response.body).to include("teams on pick total", "(pick total)", "instead (pick total)", "scores each team by <strong>pick total</strong>")
    expect(last_response.body).not_to include("league points fall by design")
  end

  it "shows the real picks and our board in the same room" do
    get "/leagues/hockey/#{league_id}/backtest"
    expect(last_response.body).to include("In the same room for both", "every other team drafting by our board")
  end

  it "is linked from the league page" do
    get "/leagues/hockey/#{league_id}"
    expect(last_response.body).to include("/backtest")
  end

  it "says so for a season before the league's history" do
    get "/leagues/hockey/#{league_id}/backtest?season=2020"
    expect(last_response.body).to include("No history for this season")
  end
end

RSpec.describe DraftTools::Web::App, "live draft board" do
  include Rack::Test::Methods

  let(:source) { DraftTools::Web::DemoLeagueSource.new }
  let(:reviews) { DraftTools::Web::DemoReviewSource.new }
  let(:app) { described_class.build(source: source, reviews: reviews, today: -> { Date.new(2026, 12, 20) }).freeze.app }
  let(:league_id) { source.leagues(:hockey, season: 2027).first.fetch(:league_id) }
  let(:base) { "/leagues/hockey/#{league_id}/draft-board" }

  def build_rack_test_session(_name)
    Rack::Test::Session.new(app, "127.0.0.1")
  end

  it "shows the clock, best available and the user's needs in demo mode" do
    get base
    expect(last_response.status).to eq(200)
    expect(last_response.body).to include("Live draft board", "Best available", "open slots", "Pick 1 of")
    expect(last_response.body).to match(/\(\+\d+ value\)/)
    expect(last_response.body).to include("Value is projected points above a replacement-level player")
  end

  it "shows a disabled Refresh data button with a note in the demo" do
    get base
    expect(last_response.body).to include("Refresh data", "Not available in demo mode")
    expect(last_response.body).to match(/<button disabled>Refresh data/)
    post "#{base}/refresh"
    expect(last_response.status).to eq(303)
  end

  it "shows a column per position by default and keeps the single list as a toggle" do
    get base
    expect(last_response.body).to include('class="pos-columns"', "By position", "One list", " pts</span>", " value</strong>", "replacement-level")
    expect(last_response.body).not_to include('class="picks"')
    get "#{base}?view=list"
    expect(last_response.body).to include('class="picks"')
    expect(last_response.body).not_to include('class="pos-columns"')
  end

  it "searches by name in the column view too" do
    get base
    name = last_response.body[/class="pname">([^<]+)</, 1]
    get "#{base}?q=#{URI.encode_www_form_component(name)}"
    expect(last_response.body).to include(name, "None left.")
  end

  it "carries the search and view through every button, in both views" do
    get "#{base}?q=a"
    forms = last_response.body.scan(%r{<form method="post"[^>]*>.*?</form>}m)
    expect(forms).not_to be_empty
    expect(forms).to all(include('name="q" value="a"'))
    get "#{base}?view=list&q=a"
    forms = last_response.body.scan(%r{<form method="post"[^>]*>.*?</form>}m)
    expect(forms).to all(include('name="view" value="list"', 'name="q" value="a"'))
  end

  it "stays on the single list after a pick made from it" do
    get "#{base}?view=list"
    id = last_response.body[/name="player_id" value="(\d+)"/, 1]
    post "#{base}/pick", "player_id" => id, "view" => "list"
    expect(last_response.headers["Location"]).to end_with("?view=list")
    post "#{base}/pick", "player_id" => "-5", "view" => "list"
    expect(last_response.headers["Location"]).to include("view=list", "error=")
  end

  it "says which draft order the board uses, and offers to randomize it" do
    get base
    expect(last_response.body).to include("Draft order:", "team list", "Randomize order", "Refresh order")
    expect(last_response.body).to match(/<button disabled title="Not available in demo mode[^"]*">Refresh order<\/button>/)
    post "#{base}/randomize-order"
    expect(last_response.status).to eq(303)
    get base
    expect(last_response.body).to include("randomized for this mock")
    expect(last_response.body).not_to include("team list, snaked")
  end

  it "won't randomize under picks already made, and says why" do
    get base
    first = last_response.body[/name="player_id" value="(\d+)"/, 1]
    post "#{base}/pick", "player_id" => first
    post "#{base}/randomize-order"
    follow_redirect!
    expect(last_response.body).to include("Start over before randomizing")
  end

  it "answers a pick with no player ID with a message, not an error page" do
    post "#{base}/pick"
    expect(last_response.status).to eq(303)
    follow_redirect!
    expect(last_response.body).to include("alert")
  end

  it "keeps the saved picks that still fit and says how many did not" do
    sessions = DraftTools::Web::DraftSessions.new(store: nil, reviews: DraftTools::Web::DemoReviewSource.new)
    draft = DraftTools::LiveDraft.new(DraftTools::Web::DemoReviewSource.new.snapshot(:hockey, 1, season: 2026))
    first = draft.available.first.player_id
    notice = sessions.send(:restore, draft, [first, -1, -2])
    expect(draft.picks.map(&:player_id)).to eq([first])
    expect(notice).to include("2 saved picks no longer fit", "pick 2")
    expect(sessions.send(:restore, DraftTools::LiveDraft.new(draft.snapshot), [first])).to be_nil
  end

  it "marks a pick, moves the clock and takes it back" do
    get base
    first = last_response.body[/name="player_id" value="(\d+)"/, 1]
    post "#{base}/pick", "player_id" => first
    expect(last_response.status).to eq(303)
    get base
    expect(last_response.body).to include("Pick 2 of")
    expect(last_response.body).not_to include(%(name="player_id" value="#{first}"))
    post "#{base}/undo"
    get base
    expect(last_response.body).to include("Pick 1 of")
  end

  it "runs the other teams to the user's turn" do
    post "#{base}/auto", "strategy" => "ours"
    get base
    expect(last_response.body).to include("on the clock")
  end

  it "says why a refused action was refused" do
    post "#{base}/pick", "player_id" => "1"
    follow_redirect!
    expect(last_response.body).to include("no such player")
  end

  it "refuses a post that comes from another site" do
    post "#{base}/pick", {"player_id" => "1"}, {"HTTP_ORIGIN" => "http://evil.example"}
    expect(last_response.status).to eq(403)
  end

  it "is linked from the league page" do
    get "/leagues/hockey/#{league_id}"
    expect(last_response.body).to include("/draft-board")
  end
end

RSpec.describe DraftTools::Web::SnapshotStore do
  let(:snapshot) do
    DraftTools::DraftSnapshot.new(game: :hockey, season: 2027, league_id: 5, league_name: "L", teams: [{id: 1, name: "A"}],
      starting_slots: {"C" => 1}, players: [])
  end

  it "saves, lists and fetches snapshots and keeps progress" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir: dir)
      expect(store.fetch(:hockey, 5, 2027)).to be_nil
      store.save(snapshot)
      expect(store.fetch(:hockey, 5, 2027).league_name).to eq("L")
      expect(store.list(:hockey).map(&:league_id)).to eq([5])
      expect(store.list(:football)).to eq([])
      expect(store.progress(:hockey, 5, 2027)).to eq(picks: [], my_team_id: nil)
      store.save_progress(:hockey, 5, 2027, picks: [1, 2], my_team_id: 3)
      expect(store.progress(:hockey, 5, 2027)).to eq(picks: [1, 2], my_team_id: 3)
    end
  end

  it "lists only saved leagues offline and answers nothing for reviews" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir: dir)
      store.save(snapshot)
      expect(DraftTools::Web::OfflineLeagueSource.new(store: store).leagues(:hockey, season: 2027))
        .to eq([{league_id: 5, name: "L", size: 1}])
      expect { DraftTools::Web::OfflineReviews.new.backtest(:hockey, 5, season: 2026) }.to raise_error(SportsIngest::NotFound)
    end
  end
end

RSpec.describe DraftTools::Web::App, "live draft board when the data is missing or damaged" do
  include Rack::Test::Methods

  let(:dir) { Dir.mktmpdir }
  let(:store) { DraftTools::Web::SnapshotStore.new(dir: dir) }
  let(:reviews) { DraftTools::Web::OfflineReviews.new }
  let(:sessions) { DraftTools::Web::DraftSessions.new(store: store, reviews: reviews) }
  let(:app) do
    described_class.build(source: DraftTools::Web::OfflineLeagueSource.new(store: store), reviews: reviews,
      sessions: sessions, today: -> { Date.new(2026, 12, 20) }).freeze.app # hockey's current season is 2027
  end
  let(:base) { "/leagues/hockey/1001/draft-board" }

  def build_rack_test_session(_name)
    Rack::Test::Session.new(app, "127.0.0.1")
  end

  after { FileUtils.remove_entry(dir) }

  def save_snapshot(season)
    store.save(DraftTools::Web::DemoReviewSource.new.snapshot(:hockey, 1001, season: season, league_name: "Demo"))
  end

  it "lists only leagues with a snapshot for the current season, and shows the board" do
    save_snapshot(2027)
    get "/"
    expect(last_response.body).to include("Demo")
    get base
    expect(last_response.status).to eq(200)
    expect(last_response.body).to include("Best available")
  end

  it "can put ESPN's order back from a saved copy while offline, and a failed save is an error message, not a 500" do
    snapshot = DraftTools::Web::DemoReviewSource.new.snapshot(:hockey, 1001, season: 2027, league_name: "Demo")
    ids = snapshot.teams.map { it[:id] }
    store.save(snapshot.with_order(ids.reverse, source: :espn).with_order(ids.rotate, source: :randomized))
    get base
    expect(last_response.body).to include("Use ESPN&#39;s order", "randomized for this mock").or include("Use ESPN's order")
    expect(last_response.body).not_to include(">Refresh order<") # hidden offline, so the way back must not need it
    post "#{base}/espn-order"
    expect(last_response.status).to eq(303)
    get base
    expect(last_response.body).to include("from ESPN, read")
    allow(store).to receive(:save).and_raise(Errno::ENOSPC)
    post "#{base}/randomize-order"
    expect(last_response.status).to eq(303)
    follow_redirect!
    expect(last_response.status).to eq(200)
    expect(last_response.body).to include("could not be saved", "nothing changed")
    allow(store).to receive(:save_progress).and_raise(Errno::ENOSPC)
    post "#{base}/reset"
    follow_redirect!
    expect(last_response.body).to include("The change was made, but it could not be saved")
  end

  it "does not list a league whose only snapshot is another season's, and answers its board with a not-found page" do
    save_snapshot(2026)
    get "/"
    expect(last_response.body).not_to include("Demo")
    get base
    expect(last_response.status).to eq(404)
  end

  it "says no snapshot is saved when the league is known but the session has none" do
    save_snapshot(2027)
    allow(sessions).to receive(:fetch).and_return(nil)
    get base
    expect(last_response.status).to eq(200)
    expect(last_response.body).to include("No snapshot")
  end

  it "sets a damaged progress file aside, keeps it, and says the draft started over" do
    save_snapshot(2027)
    FileUtils.mkdir_p(File.join(dir, "progress"))
    path = File.join(dir, "progress", "hockey-1001-2027.json")
    File.write(path, "{broken")
    get base
    expect(last_response.status).to eq(200)
    expect(last_response.body).to include("couldn&#39;t be read, so the draft starts over", "Pick 1 of")
    expect(Dir.glob("#{path}.damaged-*").size).to eq(1)
  end

  it "saves progress by writing a whole file, leaving no half-written one behind" do
    store.save_progress(:hockey, 1001, 2027, picks: [1, 2], my_team_id: 3)
    expect(store.progress(:hockey, 1001, 2027)).to eq(picks: [1, 2], my_team_id: 3)
    expect(Dir.glob(File.join(dir, "progress", "*.tmp"))).to be_empty
  end

  it "answers an ESPN failure on a button press with a page, not a crash" do
    save_snapshot(2027)
    allow(sessions).to receive(:fetch).and_raise(SportsIngest::AuthError.new("rejected", source: :espn))
    post "#{base}/undo"
    expect(last_response.status).to eq(401)
    expect(last_response.body).not_to include("rejected")
  end
end

RSpec.describe DraftTools::Web::SnapshotStore, "damaged files" do
  let(:dir) { Dir.mktmpdir }
  let(:store) { described_class.new(dir: dir) }

  after { FileUtils.remove_entry(dir) }

  it "sets aside a progress file that is valid JSON but not an object" do
    FileUtils.mkdir_p(File.join(dir, "progress"))
    path = File.join(dir, "progress", "hockey-1-2027.json")
    File.write(path, "[]")
    expect(store.progress(:hockey, 1, 2027)).to include(picks: [], damaged: a_string_matching(/\Ahockey-1-2027\.json\.damaged-/))
    expect(File.exist?(path)).to be(false)
  end

  it "writes a snapshot as a whole file, leaving no half-written one" do
    snap = DraftTools::Web::DemoReviewSource.new.snapshot(:hockey, 1001, season: 2027, league_name: "Demo")
    store.save(snap)
    expect(store.list(:hockey).map(&:league_id)).to eq([1001])
    expect(Dir.glob(File.join(dir, "snapshots", "*.tmp"))).to be_empty
  end
end

RSpec.describe DraftTools::Web::App, "live draft board refresh button" do
  include Rack::Test::Methods

  # The demo's invented data behind a non-demo source, so the board has a real-looking snapshot to refresh.
  let(:reviews) do
    Class.new(DraftTools::Web::DemoReviewSource) do
      def demo? = false

      def snapshot(game, league_id, season:, league_name: nil, fresh: false)
        super(game, league_id, season: season, league_name: league_name)
      end
    end.new
  end
  let(:dir) { Dir.mktmpdir }
  let(:sessions) { DraftTools::Web::DraftSessions.new(store: DraftTools::Web::SnapshotStore.new(dir: dir), reviews: reviews) }
  let(:source) { DraftTools::Web::DemoLeagueSource.new }
  let(:app) { described_class.build(source: source, reviews: reviews, sessions: sessions, today: -> { Date.new(2026, 12, 20) }).freeze.app }
  let(:league_id) { source.leagues(:hockey, season: 2027).first.fetch(:league_id) }
  let(:base) { "/leagues/hockey/#{league_id}/draft-board" }
  let(:session) { sessions.fetch(:hockey, {league_id: league_id, name: "L"}, 2027) }

  def build_rack_test_session(_name)
    Rack::Test::Session.new(app, "127.0.0.1")
  end

  before { allow(sessions).to receive(:warn) }
  after { FileUtils.remove_entry(dir) }

  it "offers an enabled button and the time of the saved snapshot" do
    session
    get base
    expect(last_response.body).to include("Refresh data", "Updated ")
    expect(last_response.body).not_to match(/<button disabled>Refresh data/)
    expect(last_response.body).not_to include("Refreshing…")
  end

  it "shows Refreshing…, disables the button, and reloads itself while a refresh runs" do
    session.refreshing = true
    get base
    expect(last_response.body).to include("Refreshing…", "location.reload", "refreshStarted", "defaultSelected")
    expect(last_response.body).to match(/<button disabled>Refresh data/)
  end

  it "shows the failure and keeps the board usable" do
    session.refresh_error = "Refresh failed, so the board still has the old data. ESPN couldn't be reached."
    get base
    expect(last_response.body).to include("Refresh failed", "Pick 1 of")
  end

  it "shows how many picks were lost after a refresh" do
    session.notice = "1 saved pick no longer fit the board (the data was refreshed), so the draft restarts from pick 2."
    get base
    expect(last_response.body).to include("no longer fit the board")
  end

  it "says Updated when a refresh is done" do
    sessions.refresh(session, :hockey, {league_id: league_id, name: "L"}, 2027).join
    get base
    expect(last_response.body).to include("Updated ")
    expect(session.refresh_error).to be_nil
  end

  it "answers the button with a redirect at once, the work running on a thread" do
    session
    post "#{base}/refresh"
    expect(last_response.status).to eq(303)
    deadline = Time.now + 5
    sleep 0.05 while session.refreshing && Time.now < deadline
  end

  it "hides the button offline" do
    offline = DraftTools::Web::DraftSessions.new(store: DraftTools::Web::SnapshotStore.new(dir: dir), reviews: DraftTools::Web::OfflineReviews.new)
    store = DraftTools::Web::SnapshotStore.new(dir: dir)
    store.save(reviews.snapshot(:hockey, league_id, season: 2027))
    app = described_class.build(source: source, reviews: DraftTools::Web::OfflineReviews.new, sessions: offline,
      today: -> { Date.new(2026, 12, 20) }).freeze.app
    response = Rack::MockRequest.new(app).get(base, "REMOTE_ADDR" => "127.0.0.1", "HTTP_HOST" => "127.0.0.1")
    expect(response.body).to include("Live draft board")
    expect(response.body).not_to include("Refresh data")
  end
end
