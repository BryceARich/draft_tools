# frozen_string_literal: true

require_relative "../../lib/draft_tools"

RSpec.describe DraftTools::DraftReview do
  let(:pick_class) { SportsIngest::ESPN::Read::DraftPick }
  let(:season_class) { DraftTools::RescoreHistory::Season }

  # Invented: two teams, a snake draft of two rounds, one keeper.
  let(:picks) do
    [
      pick_class.new(overall_pick: 3, round: 2, round_pick: 1, team_id: 2, player_id: 30, keeper: false),
      pick_class.new(overall_pick: 1, round: 1, round_pick: 1, team_id: 1, player_id: 10, keeper: true),
      pick_class.new(overall_pick: 2, round: 1, round_pick: 2, team_id: 2, player_id: 20, keeper: false),
      pick_class.new(overall_pick: 4, round: 2, round_pick: 2, team_id: 1, player_id: 40, keeper: false)
    ]
  end
  let(:draft) { SportsIngest::ESPN::Read::Draft.new(season: 2026, drafted: true, in_progress: false, picks: picks) }
  let(:teams) do
    [{id: 1, name: "Team One", owners: ["Manager A"]}, {id: 2, name: "Team Two", owners: ["Manager B", "Manager C"]}]
  end
  let(:seasons) do
    [
      season_class.new(player_id: 10, full_name: "Skater Ten", points: 250.5, games_played: 82),
      season_class.new(player_id: 20, full_name: "Skater Twenty", points: 120.0, games_played: 59),
      season_class.new(player_id: 30, full_name: "Goalie Thirty", points: 180.0, games_played: 40)
    ]
  end
  let(:players) do
    {10 => {name: "Skater Ten", position: "C"}, 20 => {name: "Skater Twenty", position: "D"},
     30 => {name: "Goalie Thirty", position: "G"}, 40 => {name: "Skater Forty", position: "LW"}}
  end

  def review(**options)
    described_class.new(draft: draft, teams: teams, seasons: seasons, players: players, **options)
  end

  it "lists every pick in draft order, with its team and managers" do
    rows = review.rows
    expect(rows.map(&:overall_pick)).to eq([1, 2, 3, 4])
    expect(rows.map { |r| [r.round, r.round_pick] }).to eq([[1, 1], [1, 2], [2, 1], [2, 2]])
    expect(rows[1].to_h.values_at(:team_name, :owners)).to eq(["Team Two", ["Manager B", "Manager C"]])
  end

  it "gives each player's season points and games played" do
    row = review.rows.first
    expect(row.to_h.values_at(:player_name, :position, :points, :games_played)).to eq(["Skater Ten", "C", 250.5, 82])
  end

  it "keeps keepers in place and marks them" do
    expect(review.rows.map(&:keeper)).to eq([true, false, false, false])
  end

  it "flags skaters under 60 games played" do
    expect(review.rows.values_at(0, 1).map(&:missed_time)).to eq([false, true])
  end

  it "shows a player with no line that season as 0 points and 0 games, flagged" do
    row = review.rows.last
    expect(row.to_h.values_at(:player_name, :points, :games_played, :missed_time)).to eq(["Skater Forty", 0.0, 0, true])
  end

  it "names a player nobody knows by his ESPN ID, with no points and no flag" do
    players.delete(40)
    row = review.rows.last
    expect(row.to_h.values_at(:player_name, :points, :games_played, :missed_time)).to eq(["ESPN player #40", nil, nil, nil])
  end

  describe "goalies" do
    it "aren't flagged by games played, and get no flag without a role" do
      row = review.rows[2]
      expect(row.to_h.values_at(:goalie_role, :missed_time)).to eq([nil, nil])
    end

    it "show their role and are flagged only when it dropped" do
      kept = review(goalie_roles: {30 => {role: :shared, dropped: false}}).rows[2]
      dropped = review(goalie_roles: {30 => {role: :backup, dropped: true}}).rows[2]
      expect(kept.to_h.values_at(:goalie_role, :missed_time)).to eq([:shared, false])
      expect(dropped.to_h.values_at(:goalie_role, :missed_time)).to eq([:backup, true])
    end

    it "mark a goalie whose role rose, and only him" do
      rose = review(goalie_roles: {30 => {role: :starter, dropped: false, rose: true}}).rows
      expect(rose[2].to_h.values_at(:role_up, :missed_time)).to eq([true, false])
      expect(rose.values_at(0, 1, 3).map(&:role_up).uniq).to eq([false])
    end

    it "aren't marked as moving up while the season is in progress" do
      row = review(in_progress: true, goalie_roles: {30 => {role: :starter, rose: true}}).rows[2]
      expect(row.role_up).to be(false)
    end
  end

  it "flags nobody while the season is in progress" do
    rows = review(in_progress: true, goalie_roles: {30 => {role: :backup, dropped: true}}).rows
    expect(rows.map(&:missed_time).uniq).to eq([nil])
    expect(rows[2].goalie_role).to be_nil
    expect(review(in_progress: true)).to be_in_progress
  end

  it "marks the user's picks and can show only them" do
    rows = review(my_team_id: 2).rows
    expect(rows.map(&:mine)).to eq([false, true, true, false])
    expect(review(my_team_id: 2).rows(mine_only: true).map(&:overall_pick)).to eq([2, 3])
    expect(review.rows.map(&:mine).uniq).to eq([false])
  end

  it "falls back to the team's ID when the settings don't name it" do
    teams.pop
    expect(review.rows[1].to_h.values_at(:team_name, :owners)).to eq(["Team 2", []])
  end

  it "says whether ESPN finished the draft" do
    expect(review).to be_drafted
    undrafted = SportsIngest::ESPN::Read::Draft.new(season: 2027, drafted: false, in_progress: false, picks: [])
    expect(described_class.new(draft: undrafted, teams: [], seasons: [])).not_to be_drafted
  end

  describe ".my_team_id" do
    let(:team) { Struct.new(:id, :owner_ids) }
    let(:rosters) { [team.new(1, ["{AAA-111}"]), team.new(2, ["{BBB-222}", "{CCC-333}"])] }

    it "finds the team the SWID owns, ignoring braces and case" do
      expect(described_class.my_team_id(rosters, "{ccc-333}")).to eq(2)
      expect(described_class.my_team_id(rosters, "AAA-111")).to eq(1)
    end

    it "is nil when no team matches or there's no SWID" do
      expect(described_class.my_team_id(rosters, "{ZZZ-999}")).to be_nil
      expect(described_class.my_team_id(rosters, nil)).to be_nil
      expect(described_class.my_team_id(rosters, "{}")).to be_nil
    end
  end

  describe ".missed_games_for" do
    it "keeps hockey's threshold and scales football's to the season's length" do
      expect([[:hockey, 2025], [:football, 2025], [:football, 2019]].map { described_class.missed_games_for(*it) })
        .to eq([60, 12, 11])
    end
  end
end
