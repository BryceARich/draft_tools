# frozen_string_literal: true

require "rack/test"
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
  let(:app) { described_class.build(source: source, today: -> { today }).freeze.app }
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
