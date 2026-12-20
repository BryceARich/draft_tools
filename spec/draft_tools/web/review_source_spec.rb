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
    {game: "fhl", season: 2026, scoring: {13 => 2.0}, roster_slots: {"C" => 2},
     teams: [{id: 1, name: "One", owners: ["A"]}, {id: 2, name: "Two", owners: ["B"]}]}
  end
  let(:team) { Struct.new(:id, :owner_ids) }
  let(:rosters) { [team.new(1, ["{AAA}"]), team.new(2, ["{BBB}"])] }
  let(:lines) do
    [read::PlayerStats.new(player_id: 7, full_name: "Invented Center", pro_team_id: 1, default_position_id: 1,
      game: :hockey, season: 2025, stats: {"13" => 30, "30" => 70})]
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

  it "passes on a league with no draft that season" do
    allow(drafts).to receive(:history).and_raise(SportsIngest::NotFound.new("no history", source: :espn))
    expect { source.review(:hockey, 55, season: 2026, current: false) }.to raise_error(SportsIngest::NotFound)
  end

  it "isn't a demo" do
    expect(source.demo?).to be(false)
  end
end
