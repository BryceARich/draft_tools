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
      line_class.new(player_id: 1, full_name: "Test QB", pro_team_id: 1, default_position_id: 1, game: :football,
        season: year, stats: {"3" => 4000, "4" => 30, "20" => 10, "53" => 0, "99" => 12})
    end
  end

  it "totals stat value times points" do
    season = described_class.new(rules).rescore(lines).first
    expect(season.points).to be_within(1e-9).of(4000 * 0.04 + 30 * 4.0 - 10 * 2.0)
    expect(season.by_stat).to eq("PY" => 160.0, "PTD" => 120.0, "INT" => -20.0)
    expect([season.season, season.full_name]).to eq([2025, "Test QB"])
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
