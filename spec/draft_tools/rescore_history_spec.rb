# frozen_string_literal: true

require_relative "../../lib/draft_tools"

RSpec.describe DraftTools::RescoreHistory do
  let(:rules) do
    DraftTools::ScoringRules.from_settings(game: :football, season: 2026, scoring: {3 => 0.04, 4 => 4.0, 20 => -2.0, 53 => 1.0})
  end
  let(:line_class) { SportsIngest::ESPN::Read::PlayerStats }
  # Invented values; 3 = passing yards, 4 = passing TDs, 20 = interceptions, 53 = receptions, "99" is unscored.
  let(:lines) do
    [2025, 2024].map do |year|
      line_class.new(player_id: 1, full_name: "Test QB", pro_team_id: 1, default_position_id: 1, eligible_slots: [], game: :football,
        season: year, stats: {"3" => 4000, "4" => 30, "20" => 10, "53" => 0, "99" => 12})
    end
  end

  it "totals stat value times points" do
    season = described_class.new(rules).rescore(lines).first
    expect(season.points).to be_within(1e-9).of(4000 * 0.04 + 30 * 4.0 - 10 * 2.0)
    expect(season.by_stat).to eq("PY" => 160.0, "PTD" => 120.0, "INT" => -20.0)
    expect([season.season, season.full_name]).to eq([2025, "Test QB"])
  end

  it "adds games played and points per game without changing points" do
    with_gp = lines.map do |l|
      line_class.new(player_id: 1, full_name: "Test QB", pro_team_id: 1, default_position_id: 1, eligible_slots: [], game: :football,
        season: l.season, stats: l.stats.merge("210" => 16))
    end
    season = described_class.new(rules).rescore(with_gp).first
    expect(season.games_played).to eq(16)
    expect(season.points).to be_within(1e-9).of(260.0)
    expect(season.points_per_game * season.games_played).to be_within(1e-9).of(season.points)
  end

  it "leaves points per game nil when games played is missing or 0" do
    expect(described_class.new(rules).rescore(lines).first.to_h.values_at(:games_played, :points_per_game)).to eq([nil, nil])
    zero = line_class.new(player_id: 1, full_name: "Test QB", pro_team_id: 1, default_position_id: 1, eligible_slots: [], game: :football,
      season: 2025, stats: {"4" => 1, "210" => 0})
    season = described_class.new(rules).rescore([zero]).first
    expect([season.games_played, season.points_per_game]).to eq([0, nil])
  end

  it "rescoring under different rules changes the total" do
    other = DraftTools::ScoringRules.new(game: :football, scoring: {"PY" => 0.1})
    expect(described_class.new(other).rescore(lines).first.points).to be_within(1e-9).of(400.0)
  end

  it "refuses lines from another game" do
    hockey = DraftTools::ScoringRules.new(game: :hockey, scoring: {})
    expect { described_class.new(hockey).rescore(lines) }.to raise_error(ArgumentError, /football/)
  end

  it "asks the pool for the last 3 seasons by default" do
    pool = instance_double(SportsIngest::ESPN::Read::PlayerPool)
    allow(pool).to receive(:actual_stats).and_return(lines)
    expect(described_class.new(rules).from_pool(pool).size).to eq(2)
    expect(pool).to have_received(:actual_stats).with(last: 3)
    described_class.new(rules).from_pool(pool, seasons: [2024])
    expect(pool).to have_received(:actual_stats).with(seasons: [2024])
  end
end

RSpec.describe DraftTools::RescoreHistory, "with NHL stats" do
  let(:rules) do
    DraftTools::ScoringRules.from_settings(game: :hockey, season: 2026,
      scoring: {13 => 6.0, 14 => 4.0, 19 => 1.0, 31 => 0.5, 6 => 0.2})
  end
  let(:espn) do
    SportsIngest::ESPN::Read::PlayerStats.new(player_id: 7, full_name: "Test Skater", pro_team_id: 1,
      default_position_id: 1, eligible_slots: [], game: :hockey, season: 2025, stats: {"13" => 99, "14" => 99, "31" => 100})
  end
  let(:nhl_row) do
    stats = SportsIngest::NHL::StatLine.new(season: 2025, game_type: :regular, league: "NHL", goals: 30, assists: 40,
      power_play_goals: 10, power_play_points: 25)
    SportsIngest::NHL::SeasonTotal.new(player_id: "8470000", full_name: "Test Skater", position: "C", teams: ["EDM"],
      stats: stats)
  end

  let(:nhl_row_gp) do
    stats = SportsIngest::NHL::StatLine.new(season: 2025, game_type: :regular, league: "NHL", games_played: 70,
      goals: 30, assists: 40)
    SportsIngest::NHL::SeasonTotal.new(player_id: "8470000", full_name: "Test Skater", position: "C", teams: ["EDM"],
      stats: stats)
  end

  it "takes what the NHL publishes from the NHL and the rest from ESPN" do
    season = described_class.new(rules).rescore([espn], nhl_lines: {[7, 2025] => nhl_row}).first
    expect(season.source).to eq(:nhl)
    # goals 30*6 + assists 40*4 + derived PPA (25-10)*1 + ESPN hits 100*0.5
    expect(season.points).to be_within(1e-9).of(180.0 + 160.0 + 15.0 + 50.0)
  end

  it "takes games played from the NHL row, and ESPN's when the join missed" do
    espn_gp = SportsIngest::ESPN::Read::PlayerStats.new(player_id: 7, full_name: "Test Skater", pro_team_id: 1,
      default_position_id: 1, eligible_slots: [], game: :hockey, season: 2025, stats: {"13" => 99, "30" => 80})
    nhl = described_class.new(rules).rescore([espn_gp], nhl_lines: {[7, 2025] => nhl_row_gp}).first
    expect(nhl.games_played).to eq(70)
    expect(nhl.points_per_game * 70).to be_within(1e-9).of(nhl.points)
    expect(described_class.new(rules).rescore([espn_gp], nhl_lines: {}).first.games_played).to eq(80)
  end

  it "keeps ESPN's numbers for a player the NHL join missed" do
    season = described_class.new(rules).rescore([espn], nhl_lines: {}).first
    expect(season.source).to eq(:espn)
    expect(season.points).to be_within(1e-9).of(99 * 6.0 + 99 * 4.0 + 50.0)
  end

  it "needs a player map with NHL stats" do
    pool = instance_double(SportsIngest::ESPN::Read::PlayerPool)
    expect { described_class.new(rules).from_pool(pool, nhl: double) }.to raise_error(ArgumentError, /player_map/)
  end
end

RSpec.describe DraftTools::RescoreHistory, "with slot overrides" do
  let(:line_class) { SportsIngest::ESPN::Read::PlayerStats }
  # Invented rules: sacks (stat 99) score 1 league-wide; for the D/ST slot, shutouts score 5 and sacks stay 1.
  let(:rules) do
    DraftTools::ScoringRules.new(game: :football, scoring: {"SK" => 1.0, "PY" => 0.04},
      scoring_by_slot: {"D/ST" => {"SK" => 1.0, "PA0" => 5.0}})
  end
  # ESPN stat IDs: 99 = sacks, 89 = 0 points allowed.
  let(:ids) { {sack: 99, shutout: 89} }

  def line(position:, slots:, stats:)
    line_class.new(player_id: 1, full_name: "Test", pro_team_id: 1, default_position_id: position, eligible_slots: slots,
      game: :football, season: 2025, stats: stats)
  end

  it "scores a D/ST with the D/ST slot overrides" do
    dst = line(position: 16, slots: ["D/ST", "BE", "IR"], stats: {ids[:sack].to_s => 40, ids[:shutout].to_s => 3})
    season = described_class.new(rules).rescore([dst]).first
    expect(season.points).to eq(55.0)
    expect(season.by_stat).to eq("SK" => 40.0, "PA0" => 15.0)
  end

  it "leaves a player who can fill several slots on the league-wide points" do
    flex = line(position: 2, slots: ["RB", "RB/WR", "FLEX", "BE"], stats: {ids[:sack].to_s => 40, ids[:shutout].to_s => 3})
    expect(described_class.new(rules).rescore([flex]).first.points).to eq(40.0)
  end

  it "leaves lines alone when the rules have no overrides" do
    plain = DraftTools::ScoringRules.new(game: :football, scoring: {"SK" => 1.0})
    dst = line(position: 16, slots: ["D/ST"], stats: {ids[:sack].to_s => 40, ids[:shutout].to_s => 3})
    expect(described_class.new(plain).rescore([dst]).first.points).to eq(40.0)
  end

  it "scores a projected D/ST line, whose bucket counts are fractional expectations, the same way" do
    projected = line(position: 16, slots: ["D/ST", "BE"], stats: {"99" => 38.5, "89" => 0.1, "91" => 1.85})
    rules = DraftTools::ScoringRules.new(game: :football, scoring: {"SK" => 1.0},
      scoring_by_slot: {"D/ST" => {"SK" => 1.0, "PA0" => 5.0, "PA7" => 3.0}})
    expect(described_class.new(rules).rescore([projected]).first.points).to be_within(1e-9).of(38.5 + 0.5 + 5.55)
  end

  it "does not fail on a line with no position ID" do
    unknown = line(position: nil, slots: [], stats: {"99" => 4})
    expect(described_class.new(rules).rescore([unknown]).first.points).to eq(4.0)
  end

  it "scores a D/ST with no eligible slots listed league-wide, since nothing says it is single-slot" do
    dst = line(position: 16, slots: [], stats: {ids[:sack].to_s => 40, ids[:shutout].to_s => 3})
    expect(described_class.new(rules).rescore([dst]).first.points).to eq(40.0)
  end
end
