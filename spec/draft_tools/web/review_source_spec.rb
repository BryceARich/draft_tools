# frozen_string_literal: true

require_relative "../../../lib/draft_tools/web"

RSpec.describe DraftTools::Web::ReviewSource do
  let(:read) { SportsIngest::ESPN::Read }
  let(:client) { instance_double(read::Client) }
  let(:drafts) { instance_double(read::Drafts) }
  let(:settings_reader) { instance_double(read::LeagueSettings) }
  let(:rosters_reader) { instance_double(read::Rosters) }
  let(:pool) { instance_double(read::PlayerPool) }

  # Invented league: two teams; goals (stat 13) score 2 points this season.
  let(:draft) do
    read::Draft.new(season: 2026, drafted: true, in_progress: false, picks: [
      read::DraftPick.new(overall_pick: 1, round: 1, round_pick: 1, team_id: 2, player_id: 7, keeper: false)
    ])
  end
  let(:settings) do
    {game: "fhl", season: 2026, size: 2, scoring: {13 => 2.0}, roster_slots: {"C" => 2, "G" => 1},
     teams: [{id: 1, name: "One", owners: ["A"]}, {id: 2, name: "Two", owners: ["B"]}]}
  end
  let(:team) { Struct.new(:id, :owner_ids) }
  let(:rosters) { [team.new(1, ["{AAA}"]), team.new(2, ["{BBB}"])] }
  let(:lines) do
    [read::PlayerStats.new(player_id: 7, full_name: "Invented Center", pro_team_id: 1, default_position_id: 1,
      game: :hockey, season: 2025, stats: {"13" => 30, "30" => 70}, eligible_slots: ["C"])]
  end
  let(:before) { [] }

  def goalie(id, season, games)
    read::PlayerStats.new(player_id: id, full_name: "Invented Goalie #{id}", pro_team_id: 1, default_position_id: 5,
      game: :hockey, season: season, stats: {"30" => games}, eligible_slots: ["G"])
  end

  let(:source) do
    described_class.new(client: ->(_game) { client }, pool: ->(_game) { pool }, swid: -> { "{bbb}" })
  end

  before do
    allow(read::Drafts).to receive(:new).with(client: client).and_return(drafts)
    allow(read::LeagueSettings).to receive(:new).with(client: client).and_return(settings_reader)
    allow(read::Rosters).to receive(:new).with(client: client).and_return(rosters_reader)
    allow(settings_reader).to receive(:fetch).with(55, season: 2026).and_return(settings)
    allow(rosters_reader).to receive(:fetch).with(55, season: 2026).and_return(rosters)
    allow(pool).to receive(:actual_stats).with(seasons: [2025]).and_return(lines)
    allow(pool).to receive(:actual_stats).with(seasons: [2024]).and_return(before)
  end

  it "reads a past season's draft from league history, scored under that season's rules" do
    allow(drafts).to receive(:history).with(55, season: 2026).and_return(draft)
    row = source.review(:hockey, 55, season: 2026, current: false).rows.first
    expect(row.to_h.values_at(:player_name, :position, :points, :games_played)).to eq(["Invented Center", "C", 60.0, 70])
    expect(row.missed_time).to be(false)
  end

  it "finds the user's team from the SWID" do
    allow(drafts).to receive(:history).and_return(draft)
    review = source.review(:hockey, 55, season: 2026, current: false)
    expect(review.my_team_id).to eq(2)
    expect(review.rows.first.mine).to be(true)
  end

  it "reads the current season's draft from the league, as a season in progress" do
    allow(drafts).to receive(:fetch).with(55, season: 2026).and_return(draft)
    review = source.review(:hockey, 55, season: 2026, current: true)
    expect(review).to be_in_progress
    expect(review.rows.first.missed_time).to be_nil
  end

  it "has no points yet when the pool has no lines for the season" do
    allow(drafts).to receive(:fetch).and_return(draft)
    allow(pool).to receive(:actual_stats).and_raise(SportsIngest::NotFound.new("no season", source: :espn))
    row = source.review(:hockey, 55, season: 2026, current: true).rows.first
    expect(row.to_h.values_at(:player_name, :points)).to eq(["ESPN player #7", nil])
  end

  describe "goalies" do
    let(:picks) do
      [8, 9, 10].each_with_index.map do |id, i|
        read::DraftPick.new(overall_pick: i + 1, round: 1, round_pick: i + 1, team_id: 1, player_id: id, keeper: false)
      end
    end
    let(:draft) { read::Draft.new(season: 2026, drafted: true, in_progress: false, picks: picks) }
    # 8: backup to starter; 9: starter to backup; 10: starter who missed the whole season.
    let(:lines) { [goalie(8, 2025, 60), goalie(9, 2025, 20)] }
    let(:before) { [goalie(8, 2024, 15), goalie(9, 2024, 60), goalie(10, 2024, 62)] }

    before { allow(drafts).to receive(:history).and_return(draft) }

    it "get C2-04's role, flagged when it dropped and marked when it rose" do
      rows = source.review(:hockey, 55, season: 2026, current: false).rows
      expect(rows.map { |r| r.to_h.values_at(:player_id, :goalie_role, :missed_time, :role_up) })
        .to eq([[8, :starter, false, true], [9, :backup, true, false], [10, nil, true, false]])
    end

    it "get no roles for the season in progress" do
      allow(drafts).to receive(:fetch).and_return(draft)
      rows = source.review(:hockey, 55, season: 2026, current: true).rows
      expect(rows.map(&:goalie_role).uniq).to eq([nil])
    end
  end

  it "passes on a league with no draft that season" do
    allow(drafts).to receive(:history).and_raise(SportsIngest::NotFound.new("no history", source: :espn))
    expect { source.review(:hockey, 55, season: 2026, current: false) }.to raise_error(SportsIngest::NotFound)
  end

  it "isn't a demo" do
    expect(source.demo?).to be(false)
  end
end

RSpec.describe DraftTools::Web::ReviewSource, "#backtest" do
  let(:read) { SportsIngest::ESPN::Read }
  let(:client) { instance_double(read::Client) }
  let(:drafts) { instance_double(read::Drafts) }
  let(:settings_reader) { instance_double(read::LeagueSettings) }
  let(:pool) { instance_double(read::PlayerPool) }
  let(:source) { described_class.new(client: ->(_game) { client }, pool: ->(_game) { pool }, swid: -> { nil }) }

  # An invented one-slot league of two teams. Players 1-3 are centres; the board likes 1 > 2 > 3 from
  # the projections, and in 2025-26 player 3 turned out best.
  let(:settings) do
    {game: "fhl", season: 2026, size: 2, scoring: {13 => 2.0}, roster_slots: {"C" => 1},
     teams: [{id: 1, name: "One", owners: ["A"]}, {id: 2, name: "Two", owners: ["B"]}]}
  end
  let(:picks) do
    [read::DraftPick.new(overall_pick: 1, round: 1, round_pick: 1, team_id: 1, player_id: 2, keeper: false),
      read::DraftPick.new(overall_pick: 2, round: 1, round_pick: 2, team_id: 2, player_id: 3, keeper: false)]
  end

  def line(id, season, goals)
    read::PlayerStats.new(player_id: id, full_name: "Invented #{id}", pro_team_id: 1, default_position_id: 1,
      game: :hockey, season: season, stats: {"13" => goals, "30" => 70}, eligible_slots: ["C"])
  end

  before do
    allow(read::Drafts).to receive(:new).with(client: client).and_return(drafts)
    allow(read::LeagueSettings).to receive(:new).with(client: client).and_return(settings_reader)
    allow(drafts).to receive(:history).with(55, season: 2026)
      .and_return(read::Draft.new(season: 2026, drafted: true, in_progress: false, picks: picks))
    allow(settings_reader).to receive(:fetch).with(55, season: 2026).and_return(settings)
    allow(pool).to receive(:projected_stats).with(seasons: [2025]).and_return([line(1, 2025, 40), line(2, 2025, 30), line(3, 2025, 10)])
    allow(pool).to receive(:actual_stats).with(seasons: [2025]).and_return([line(1, 2025, 20), line(2, 2025, 25), line(3, 2025, 45)])
    allow(pool).to receive(:actual_stats).with(seasons: [2024]).and_return([line(1, 2024, 38), line(2, 2024, 28), line(3, 2024, 8)])
    allow(pool).to receive(:actual_stats).with(seasons: [2023]).and_raise(SportsIngest::NotFound.new("none", source: :espn))
    allow(pool).to receive(:actual_stats).with(seasons: [2022]).and_raise(SportsIngest::NotFound.new("none", source: :espn))
  end

  it "builds the board from before the season and scores the real draft by that season's points" do
    report = source.backtest(:hockey, 55, season: 2026)
    first = report.views.first
    expect(first.best_overall).to eq(1) # the board's best, from the projection and history
    expect(first.points[:taken]).to eq(50.0) # player 2 scored 25 goals at 2 points
    expect(report.summary[:totals][:real]).to eq(50.0 + 90.0)
    expect(report.team(1)).to eq("One")
    expect(report.backtest.options.fetch(:shape)).to eq([]) # hockey has no bench rule
    expect(report.name(3)).to eq("Invented 3")
  end

  it "refuses a league that isn't scored by points" do
    allow(settings_reader).to receive(:fetch).and_return(settings.merge(scoring_type: "H2H_CATEGORY"))
    expect { source.backtest(:hockey, 55, season: 2026) }.to raise_error(DraftTools::ScoringRules::UnsupportedFormat)
  end
end

RSpec.describe DraftTools::Web::ReviewSource, "football" do
  let(:read) { SportsIngest::ESPN::Read }
  let(:client) { instance_double(read::Client) }
  let(:drafts) { instance_double(read::Drafts) }
  let(:settings_reader) { instance_double(read::LeagueSettings) }
  let(:rosters_reader) { instance_double(read::Rosters) }
  let(:pool) { instance_double(read::PlayerPool) }
  let(:source) { described_class.new(client: ->(_game) { client }, pool: ->(_game) { pool }, swid: -> { nil }) }
  let(:team) { Struct.new(:id, :owner_ids) }

  # Invented league: two teams, QB and RB slots; passing yards (stat 3) score 0.1, rushing yards (stat 24) 0.1.
  let(:settings) do
    {game: "ffl", season: 2025, size: 2, scoring: {3 => 0.1, 24 => 0.1}, roster_slots: {"QB" => 1, "RB" => 1},
     teams: [{id: 1, name: "One", owners: ["A"]}, {id: 2, name: "Two", owners: ["B"]}]}
  end
  let(:picks) do
    [read::DraftPick.new(overall_pick: 1, round: 1, round_pick: 1, team_id: 1, player_id: 1, keeper: false),
      read::DraftPick.new(overall_pick: 2, round: 1, round_pick: 2, team_id: 2, player_id: 2, keeper: false)]
  end

  def line(id, season, position_id, slots, stats)
    read::PlayerStats.new(player_id: id, full_name: "Invented #{id}", pro_team_id: 1, default_position_id: position_id,
      game: :football, season: season, stats: stats, eligible_slots: slots)
  end

  before do
    allow(read::Drafts).to receive(:new).with(client: client).and_return(drafts)
    allow(read::LeagueSettings).to receive(:new).with(client: client).and_return(settings_reader)
    allow(read::Rosters).to receive(:new).with(client: client).and_return(rosters_reader)
    allow(drafts).to receive(:history).with(55, season: 2025)
      .and_return(read::Draft.new(season: 2025, drafted: true, in_progress: false, picks: picks))
    allow(settings_reader).to receive(:fetch).with(55, season: 2025).and_return(settings)
    allow(rosters_reader).to receive(:fetch).and_return([team.new(1, []), team.new(2, [])])
  end

  describe "#review" do
    before do
      allow(pool).to receive(:actual_stats).with(seasons: [2025]).and_return([
        line(1, 2025, 1, %w[QB BE], {"3" => 4000, "210" => 17}),
        line(2, 2025, 2, %w[RB BE], {"24" => 800, "210" => 9})
      ])
    end

    it "names football positions, reads games from stat 210 and flags under 12 games (scaled to 17)" do
      review = source.review(:football, 55, season: 2025, current: false)
      expect(review.rows.map { it.to_h.values_at(:position, :points, :games_played, :missed_time) })
        .to eq([["QB", 400.0, 17, false], ["RB", 80.0, 9, true]])
      expect(review.missed_games).to eq(12)
    end

    it "scales the threshold to a 16-game season" do
      allow(drafts).to receive(:history).with(55, season: 2019)
        .and_return(read::Draft.new(season: 2019, drafted: true, in_progress: false, picks: picks))
      allow(settings_reader).to receive(:fetch).with(55, season: 2019).and_return(settings)
      allow(pool).to receive(:actual_stats).with(seasons: [2019]).and_return([])
      expect(source.review(:football, 55, season: 2019, current: false).missed_games).to eq(11)
    end
  end

  describe "#backtest" do
    before do
      allow(pool).to receive(:projected_stats).with(seasons: [2025]).and_return([
        line(1, 2025, 1, %w[QB BE], {"3" => 4000}), line(2, 2025, 2, %w[RB BE], {"24" => 700}),
        line(3, 2025, 2, %w[RB BE], {"24" => 1300}), line(4, 2025, 1, %w[QB BE], {"3" => 3000})
      ])
      allow(pool).to receive(:actual_stats).with(seasons: [2025]).and_return([
        line(1, 2025, 1, %w[QB BE], {"3" => 3000, "210" => 17}), line(2, 2025, 2, %w[RB BE], {"24" => 400, "210" => 5}),
        line(3, 2025, 2, %w[RB BE], {"24" => 1500, "210" => 17}), line(4, 2025, 1, %w[QB BE], {"3" => 2000, "210" => 17})
      ])
      allow(pool).to receive(:actual_stats).with(seasons: [2024]).and_return([])
      allow(pool).to receive(:actual_stats).with(seasons: [2023]).and_return([])
      allow(pool).to receive(:actual_stats).with(seasons: [2022]).and_return([])
    end

    it "replays the draft with football slots and counts games from stat 210 for healthy totals" do
      report = source.backtest(:football, 55, season: 2025)
      expect(report.summary[:totals][:real]).to eq(300.0 + 40.0)
      expect(report.views.last.best_overall).to eq(4) # the QB left: most over an empty replacement slot
      expect(report.healthy_summary[:totals][:real]).to eq(300.0) # player 2 played 5 of 17
      expect(report.backtest.options.fetch(:shape)).to eq([:skill_depth]) # the football bench rule (ADR 0101)
    end
  end
end

RSpec.describe DraftTools::Web::ReviewSource, "#snapshot" do
  let(:read) { SportsIngest::ESPN::Read }
  let(:client) { instance_double(read::Client) }
  let(:settings_reader) { instance_double(read::LeagueSettings) }
  let(:rosters_reader) { instance_double(read::Rosters) }
  let(:pool) { instance_double(read::PlayerPool) }
  let(:team) { Struct.new(:id, :owner_ids) }
  let(:source) do
    described_class.new(client: ->(_game) { client }, pool: ->(_game) { pool }, swid: -> { "{bbb}" },
      fresh_client: ->(_game) { client }, fresh_pool: ->(_game) { pool })
  end

  # Invented league and players: two teams, one centre and one bench spot each, goals (stat 13) worth
  # 2 points. The players are the library's own model classes (so the fields are the ones ESPN reads
  # return) filled with made-up values; no ESPN content and nothing from a real league is copied.
  let(:settings) do
    {game: "fhl", season: 2026, size: 2, scoring: {13 => 2.0}, roster_slots: {"C" => 1, "BE" => 1},
     teams: [{id: 1, name: "One", owners: ["A"]}, {id: 2, name: "Two", owners: ["B"]}]}
  end

  def line(id, season, goals, name: "Invented #{id}")
    read::PlayerStats.new(player_id: id, full_name: name, pro_team_id: 1, default_position_id: 1, game: :hockey,
      season: season, stats: {"13" => goals, "30" => 70}, eligible_slots: ["C"])
  end

  let(:espn_settings) { {"settings" => {"draftSettings" => {"pickOrder" => [2, 1], "orderType" => "RANDOM", "date" => 1_800_000_000_000}}} }

  before do
    allow(client).to receive(:league).with(55, season: 2026, views: ["mSettings"]).and_return(espn_settings)
    allow(read::LeagueSettings).to receive(:new).with(client: client).and_return(settings_reader)
    allow(read::Rosters).to receive(:new).with(client: client).and_return(rosters_reader)
    allow(settings_reader).to receive(:fetch).with(55, season: 2026).and_return(settings)
    allow(rosters_reader).to receive(:fetch).with(55, season: 2026).and_return([team.new(1, ["{AAA}"]), team.new(2, ["{BBB}"])])
    allow(pool).to receive(:projected_stats).with(seasons: [2025])
      .and_return([line(1, 2025, 40), line(2, 2025, 30), line(3, 2025, 20), line(4, 2025, 10)])
    allow(pool).to receive(:actual_stats).with(seasons: [2025])
      .and_return([line(1, 2025, 38), line(2, 2025, 28), line(3, 2025, 18), line(4, 2025, 8)])
    allow(pool).to receive(:actual_stats).with(seasons: [2024]).and_return([])
    allow(pool).to receive(:actual_stats).with(seasons: [2023]).and_raise(SportsIngest::NotFound.new("none", source: :espn))
    allow(pool).to receive(:actual_stats).with(seasons: [2022]).and_raise(SportsIngest::NotFound.new("none", source: :espn))
  end

  it "turns the league's settings and ESPN's player data into the board's snapshot" do
    snapshot = source.snapshot(:hockey, 55, season: 2026, league_name: "Invented League")
    expect(snapshot.teams).to eq([{id: 1, name: "One"}, {id: 2, name: "Two"}])
    expect(snapshot.my_team_id).to eq(2) # the SWID's team
    expect(snapshot.league_name).to eq("Invented League")
    expect(snapshot.starting_slots).to eq("C" => 1)
    expect(snapshot.bench).to eq(1)
    expect(snapshot.players.map(&:player_id)).to eq([1, 2, 3, 4]) # best value first
    expect(snapshot.players.first.to_h.values_at(:name, :slots)).to eq(["Invented 1", ["C"]])
    expect(snapshot.players.map(&:value)).to eq(snapshot.players.map(&:value).sort.reverse)
  end

  it "reads past the gem's cache when asked for a fresh snapshot" do
    fresh_client = instance_double(read::Client)
    allow(fresh_client).to receive(:league).and_return(espn_settings)
    allow(read::LeagueSettings).to receive(:new).with(client: fresh_client).and_return(settings_reader)
    allow(read::Rosters).to receive(:new).with(client: fresh_client).and_return(rosters_reader)
    cached = ->(_game) { raise "the cached reader must not be used for a refresh" }
    source = described_class.new(client: cached, pool: cached, swid: -> { "{bbb}" },
      fresh_client: ->(_game) { fresh_client }, fresh_pool: ->(_game) { pool })
    expect(source.snapshot(:hockey, 55, season: 2026, fresh: true).players.map(&:player_id)).to eq([1, 2, 3, 4])
    expect { source.snapshot(:hockey, 55, season: 2026) }.to raise_error(/cached reader/)
  end

  it "builds its fresh readers over an HTTP client with no cache around it" do
    http = instance_double(SportsIngest::HTTP::Client)
    allow(SportsIngest::HTTP::Client).to receive(:new).with(source: :espn).and_return(http)
    expect(SportsIngest::ESPN::Read::Client).to receive(:new).with(game: :hockey, http: http).and_call_original
    described_class.new.instance_variable_get(:@fresh_client).call(:hockey)
  end

  it "takes the draft order from ESPN's draft settings, and says where it came from" do
    snapshot = source.snapshot(:hockey, 55, season: 2026)
    expect(snapshot.draft_order).to eq([2, 1])
    expect(snapshot.order_source).to eq(:espn)
    expect(snapshot.order_at).not_to be_nil
    expect([snapshot.order_read, snapshot.espn_order]).to eq([:ok, [2, 1]])
  end

  it "falls back to the team list when ESPN has no usable order" do
    allow(client).to receive(:league).and_return({"settings" => {"draftSettings" => {"pickOrder" => [9, 1]}}})
    snapshot = source.snapshot(:hockey, 55, season: 2026)
    expect(snapshot.draft_order).to be_nil
    expect(snapshot.order_source).to eq(:team_list)
    expect(snapshot.order).to eq([1, 2])
    expect(snapshot.order_read).to eq(:none) # asked, and ESPN had none: not the same as a failed read
  end

  it "falls back to the team list when ESPN can't be asked for the order, whatever the failure" do
    [SportsIngest::SourceChangedError, SportsIngest::HTTPError, SportsIngest::AuthError].each do |error|
      allow(client).to receive(:league).and_raise(error.new("failed", source: :espn))
      snapshot = source.snapshot(:hockey, 55, season: 2026)
      expect([snapshot.order_source, snapshot.order_read]).to eq([:team_list, :failed])
    end
  end

  it "reads the order past the cache even for an ordinary snapshot" do
    cached = instance_double(read::Client)
    allow(cached).to receive(:league).and_raise("the cached reader must not be used for the order")
    allow(read::LeagueSettings).to receive(:new).with(client: cached).and_return(settings_reader)
    allow(read::Rosters).to receive(:new).with(client: cached).and_return(rosters_reader)
    source = described_class.new(client: ->(_game) { cached }, pool: ->(_game) { pool }, swid: -> { "{bbb}" },
      fresh_client: ->(_game) { client }, fresh_pool: ->(_game) { pool })
    expect(source.snapshot(:hockey, 55, season: 2026).order_source).to eq(:espn)
  end

  it "names players from the projection even when last season has no line for them" do
    allow(pool).to receive(:actual_stats).with(seasons: [2025]).and_return([line(1, 2025, 38)])
    snapshot = source.snapshot(:hockey, 55, season: 2026)
    expect(snapshot.players.map(&:name)).to include("Invented 4")
  end

  it "discounts a player with no line last season when the availability option is on, and not otherwise" do
    allow(pool).to receive(:projected_stats).with(seasons: [2025])
      .and_return([line(1, 2025, 40), line(2, 2025, 30), line(3, 2025, 20), line(4, 2025, 45)])
    allow(pool).to receive(:actual_stats).with(seasons: [2024]).and_return([line(1, 2024, 38), line(2, 2024, 28), line(3, 2024, 18)])
    plain = source.snapshot(:hockey, 55, season: 2026)
    guarded = described_class.new(client: ->(_game) { client }, pool: ->(_game) { pool }, swid: -> { "{bbb}" },
      fresh_client: ->(_game) { client }, fresh_pool: ->(_game) { pool }, board_options: {availability: {unproven: 0.5, seen_in: :last_season}}).snapshot(:hockey, 55, season: 2026)
    expect(plain.players.first.player_id).to eq(4) # the board believes the projection
    expect(guarded.players.map(&:player_id)).not_to start_with(4) # player 4 has no line last season
    expect(guarded.players.find { it.player_id == 4 }.projected_points).to be < plain.players.find { it.player_id == 4 }.projected_points
  end

  it "discounts nothing when last season can't be read, and treats a line without a games stat as no line" do
    allow(pool).to receive(:projected_stats).with(seasons: [2025])
      .and_return([line(1, 2025, 40), line(2, 2025, 30), line(3, 2025, 20), line(4, 2025, 45)])
    options = {availability: {unproven: 0.5, seen_in: :last_season}}
    guard = ->(opts) { described_class.new(client: ->(_game) { client }, pool: ->(_game) { pool }, swid: -> { "{bbb}" },
      fresh_client: ->(_game) { client }, fresh_pool: ->(_game) { pool }, board_options: opts) }
    allow(pool).to receive(:actual_stats).with(seasons: [2024]).and_raise(SportsIngest::NotFound.new("none", source: :espn))
    expect(guard.(options).snapshot(:hockey, 55, season: 2026).players.first.player_id).to eq(4)
    statless = read::PlayerStats.new(player_id: 4, full_name: "Invented 4", pro_team_id: 1, default_position_id: 1, game: :hockey,
      season: 2024, stats: {}, eligible_slots: ["C"])
    allow(pool).to receive(:actual_stats).with(seasons: [2024]).and_return([line(1, 2024, 38), line(2, 2024, 28), line(3, 2024, 18), statless])
    expect(guard.(options).snapshot(:hockey, 55, season: 2026).players.map(&:player_id)).not_to start_with(4)
  end

  it "spares a player who missed last season but played in an earlier one when the option looks at the history" do
    allow(pool).to receive(:projected_stats).with(seasons: [2025])
      .and_return([line(1, 2025, 40), line(2, 2025, 30), line(3, 2025, 20), line(4, 2025, 45)])
    allow(pool).to receive(:actual_stats).with(seasons: [2024]).and_return([line(1, 2024, 38), line(2, 2024, 28), line(3, 2024, 18)])
    allow(pool).to receive(:actual_stats).with(seasons: [2023]).and_return([line(4, 2023, 40)])
    build = ->(scope) { described_class.new(client: ->(_game) { client }, pool: ->(_game) { pool }, swid: -> { "{bbb}" },
      fresh_client: ->(_game) { client }, fresh_pool: ->(_game) { pool }, board_options: {availability: {unproven: 0.5, seen_in: scope}}).snapshot(:hockey, 55, season: 2026) }
    expect(build.(:last_season).players.map(&:player_id)).not_to start_with(4)
    expect(build.(:history).players.first.player_id).to eq(4)
  end

  it "refuses a league that isn't scored by points" do
    allow(settings_reader).to receive(:fetch).and_return(settings.merge(scoring_type: "H2H_CATEGORY"))
    expect { source.snapshot(:hockey, 55, season: 2026) }.to raise_error(DraftTools::ScoringRules::UnsupportedFormat)
  end
end
