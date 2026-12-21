# frozen_string_literal: true

require_relative "../../lib/draft_tools"

RSpec.describe DraftTools::GamesOverrides do
  let(:rules) { DraftTools::ScoringRules.new(game: :hockey, scoring: {"G" => 3}) }
  let(:blend) { DraftTools::ProjectionBlend.new(rules, weights: {1 => 0.5, 2 => 0.5}) }
  let(:json) do
    {"2025" => {"1" => {"setting" => "full"}, "2" => {"setting" => "partial", "games" => 41},
                "3" => {"setting" => "none"}}}.to_json
  end

  def season(id, year, points, games)
    DraftTools::RescoreHistory::Season.new(player_id: id, full_name: "P#{id}", season: year, points: points,
      by_stat: {}, source: :espn, games_played: games)
  end

  def blended(overrides)
    history = [1, 2, 3, 4].flat_map { [season(it, 2025, 20.0, 20), season(it, 2024, 100.0, 82)] }
    blend.blend(projected: [], history: history, season: 2026, overrides: overrides).to_h { [it.player_id, it] }
  end

  it "rescales a full season to the season's games, a partial one to its games, and drops none" do
    rows = blended(described_class.from_json(json))
    expect(rows[1].components[1]).to be_within(1e-9).of(20.0 / 20 * 82)
    expect(rows[2].components[1]).to be_within(1e-9).of(20.0 / 20 * 41)
    expect(rows[3].components.keys).to eq([2])
    expect(rows[3].projected_points).to eq(100.0)
    expect(rows[4].components[1]).to eq(20.0)
  end

  it "reports what it changed so the board can show it" do
    rows = blended(described_class.from_json(json))
    expect(rows[1].overrides).to eq(2025 => described_class::Override.new(setting: :full, games: 82))
    expect(rows[2].overrides[2025].games).to eq(41)
    expect(rows[3].overrides[2025].setting).to eq(:none)
    expect(rows[4].overrides).to be_nil
  end

  it "shows the override on the board row" do
    settings = {game: "fhl", size: 1, roster_slots: {"C" => 1}}
    row = DraftTools::ValueBoard.new(settings).build([blended(described_class.from_json(json))[2]],
      eligibility: {2 => %w[C]}).rows.first
    expect(row.games_override[2025].setting).to eq(:partial)
  end

  it "leaves a season with no games played as it is" do
    history = [season(1, 2025, 0.0, 0)]
    adjusted, = described_class.from_json(json).apply(history, season_games: ->(_) { 82 })
    expect(adjusted.first.points).to eq(0.0)
  end

  it "changes nothing without overrides, and reads no file when none is named" do
    expect(blended(nil)[1].components[1]).to eq(20.0)
    expect(described_class.from_env({})).to be_empty
    expect(described_class.from_env(described_class::ENV_VAR => "/no/such/file")).to be_empty
  end

  it "rejects a bad setting and a partial with no games" do
    expect { described_class.from_json({"2025" => {"1" => {"setting" => "some"}}}.to_json) }.to raise_error(ArgumentError)
    expect { described_class.from_json({"2025" => {"1" => {"setting" => "partial"}}}.to_json) }.to raise_error(ArgumentError)
    expect { described_class.from_json("not json") }.to raise_error(ArgumentError)
  end
end

RSpec.describe DraftTools::GamesOverrides, "what it reports" do
  let(:rules) { DraftTools::ScoringRules.new(game: :hockey, scoring: {"G" => 3}) }

  def season(id, year, games)
    DraftTools::RescoreHistory::Season.new(player_id: id, full_name: "P#{id}", season: year, points: 10.0,
      by_stat: {}, source: :espn, games_played: games)
  end

  it "reports nothing for a season with no games played, or one the blend didn't use" do
    overrides = described_class.from_json({"2025" => {"1" => {"setting" => "full"}},
                                           "2020" => {"2" => {"setting" => "none"}}}.to_json)
    rows = DraftTools::ProjectionBlend.new(rules, weights: {1 => 1}).blend(projected: [],
      history: [season(1, 2025, 0), season(2, 2025, 30), season(2, 2020, 30)], season: 2026, overrides: overrides)
    expect(rows.map(&:overrides)).to eq([nil, nil])
  end

  it "rejects malformed choices" do
    expect { described_class.from_json({"2025" => {"1" => {}}}.to_json) }.to raise_error(ArgumentError)
    expect { described_class.from_json({"2025" => [1]}.to_json) }.to raise_error(ArgumentError)
  end
end
