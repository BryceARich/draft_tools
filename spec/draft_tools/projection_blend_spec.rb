# frozen_string_literal: true

require_relative "../../lib/draft_tools"

RSpec.describe DraftTools::ProjectionBlend do
  let(:rules) { DraftTools::ScoringRules.new(game: :football, scoring: {"PY" => 0.1}) }
  let(:season_class) { DraftTools::RescoreHistory::Season }

  def season(id, year, points, source: :espn)
    season_class.new(player_id: id, full_name: "P#{id}", season: year, points: points, by_stat: {}, source: source)
  end

  it "weights the projection and past seasons and renormalises over what a player has" do
    blend = described_class.new(rules, weights: {projection: 0.5, 1 => 0.3, 2 => 0.2})
    rows = blend.blend(
      projected: [season(1, 2026, 300.0), season(2, 2026, 200.0)],
      history: [season(1, 2025, 200.0), season(1, 2024, 100.0), season(2, 2025, 100.0, source: :nhl)],
      season: 2026
    )
    one, two = rows
    expect(one.projected_points).to be_within(1e-9).of(300 * 0.5 + 200 * 0.3 + 100 * 0.2)
    expect(one.weights.values.sum).to be_within(1e-9).of(1.0)
    expect(two.projected_points).to be_within(1e-9).of((200 * 0.5 + 100 * 0.3) / 0.8)
    expect(two.sources).to eq(projection: :espn, 1 => :nhl)
  end

  it "uses history alone for a player with no projection, and the projection alone for a rookie" do
    rows = described_class.new(rules).blend(projected: [season(2, 2026, 150.0)], history: [season(1, 2025, 90.0)],
      season: 2026)
    expect(rows.to_h { [it.player_id, it.projected_points] }).to eq(1 => 90.0, 2 => 150.0)
  end

  it "ignores seasons with no weight or not before the projected season" do
    blend = described_class.new(rules, weights: {1 => 1})
    rows = blend.blend(projected: [season(1, 2026, 999.0)], history: [season(1, 2025, 50.0), season(1, 2023, 7.0),
      season(1, 2026, 5.0)], season: 2026)
    expect(rows.map(&:projected_points)).to eq([50.0])
    expect(rows.first.components.keys).to eq([1])
  end

  it "sorts best first" do
    rows = described_class.new(rules).blend(projected: [season(1, 2026, 10.0), season(2, 2026, 20.0)], history: [],
      season: 2026)
    expect(rows.map(&:player_id)).to eq([2, 1])
  end

  it "reports how far back the weights reach" do
    expect(described_class.new(rules).lookback).to eq(3)
    expect(described_class.new(rules, weights: {projection: 1}).lookback).to eq(0)
    expect(described_class.new(rules, weights: {projection: 1, 2 => 0, 1 => 1}).lookback).to eq(1)
  end

  it "rejects bad weights" do
    expect { described_class.new(rules, weights: {0 => 1}) }.to raise_error(ArgumentError, /seasons back/)
    expect { described_class.new(rules, weights: {projection: -1}) }.to raise_error(ArgumentError, /number/)
    expect { described_class.new(rules, weights: {projection: 0}) }.to raise_error(ArgumentError, /positive/)
    expect { described_class.new(rules, weights: [1]) }.to raise_error(ArgumentError, /Hash/)
  end

  describe "#from_pool" do
    let(:line_class) { SportsIngest::ESPN::Read::PlayerStats }
    let(:pool) { instance_double(SportsIngest::ESPN::Read::PlayerPool, current_season: 2026) }

    def line(year, yards)
      line_class.new(player_id: 1, full_name: "Test QB", pro_team_id: 1, default_position_id: 1, eligible_slots: [], game: :football,
        season: year, stats: {"3" => yards})
    end

    it "fetches the projection and the weighted history, and rescores both under the rules" do
      allow(pool).to receive(:projected_stats).and_return([line(2026, 4000)])
      allow(pool).to receive(:actual_stats).and_return([line(2024, 3000), line(2025, 3500)])
      blend = described_class.new(rules, weights: {projection: 0.5, 1 => 0.3, 2 => 0.2})
      row = blend.from_pool(pool).first
      expect(pool).to have_received(:projected_stats).with(seasons: [2026])
      expect(pool).to have_received(:actual_stats).with(seasons: [2024, 2025])
      expect(row.projected_points).to be_within(1e-9).of(400 * 0.5 + 350 * 0.3 + 300 * 0.2)
    end

    it "skips the requests it has no weight for" do
      allow(pool).to receive(:projected_stats).and_return([line(2026, 4000)])
      row = described_class.new(rules, weights: {projection: 1}).from_pool(pool, season: 2026).first
      expect(row.projected_points).to be_within(1e-9).of(400.0)
    end
  end
end

RSpec.describe DraftTools::ProjectionBlend, "backtest seasons" do
  let(:rules) { DraftTools::ScoringRules.new(game: :hockey, scoring: {"G" => 3}) }

  def season(id, year, points)
    DraftTools::RescoreHistory::Season.new(player_id: id, full_name: "P#{id}", season: year, points: points,
      by_stat: {}, source: :espn)
  end

  it "uses nothing dated after the season: later projections and seasons are dropped" do
    rows = described_class.new(rules, weights: {projection: 0.5, 1 => 0.3, 2 => 0.2}).blend(
      projected: [season(1, 2025, 300.0), season(1, 2026, 9_999.0), season(2, 2026, 9_999.0)],
      history: [season(1, 2024, 200.0), season(1, 2023, 100.0), season(1, 2025, 5_000.0), season(1, 2026, 5_000.0)],
      season: 2025
    )
    expect(rows.map(&:player_id)).to eq([1])
    expect(rows.first.components).to eq(projection: 300.0, 1 => 200.0, 2 => 100.0)
  end
end
