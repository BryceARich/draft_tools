# frozen_string_literal: true

require_relative "../../lib/draft_tools"

RSpec.describe DraftTools::AsOf do
  let(:season_class) { DraftTools::RescoreHistory::Season }
  let(:rules) { DraftTools::ScoringRules.new(game: :hockey, scoring: {"G" => 3}) }
  let(:as_of) { described_class.new(:hockey, Date.new(2025, 9, 15)) }

  def season(id, year, points)
    season_class.new(player_id: id, full_name: "P#{id}", season: year, points: points, by_stat: {}, source: :espn,
      games_played: 70)
  end

  it "drafts the season about to start, in the offseason" do
    expect(as_of.season).to eq(2025)
    expect(described_class.new(:hockey, Date.new(2025, 7, 1)).season).to eq(2025)
    expect(described_class.new(:football, Date.new(2025, 3, 1)).season).to eq(2025)
  end

  it "rejects a date during a season" do
    expect { described_class.new(:hockey, Date.new(2026, 1, 10)) }.to raise_error(ArgumentError, /during a hockey season/)
    expect { described_class.new(:hockey, Date.new(2025, 6, 30)) }.to raise_error(ArgumentError)
    expect { described_class.new(:soccer, Date.new(2025, 9, 15)) }.to raise_error(ArgumentError, /unknown game/)
  end

  it "counts a season as history only once it has finished" do
    expect(as_of.finished?(2024)).to be(true)
    expect(as_of.finished?(2025)).to be(false)
    expect(as_of.history_seasons(3)).to eq([2022, 2023, 2024])
  end

  describe "with ProjectionBlend" do
    let(:blend) { DraftTools::ProjectionBlend.new(rules, weights: {projection: 0.5, 1 => 0.3, 2 => 0.2}) }

    it "leaves out history and projections dated after the date" do
      rows = blend.blend(
        projected: [season(1, 2025, 300.0), season(1, 2026, 9_999.0)],
        history: [season(1, 2024, 200.0), season(1, 2023, 100.0), season(1, 2025, 5_000.0), season(2, 2025, 5_000.0)],
        season: 2025, as_of: as_of
      )
      expect(rows.map(&:player_id)).to eq([1])
      expect(rows.first.components).to eq(projection: 300.0, 1 => 200.0, 2 => 100.0)
    end

    it "refuses a season other than the one being drafted" do
      expect { blend.blend(projected: [], history: [], season: 2026, as_of: as_of) }.to raise_error(ArgumentError)
    end
  end

  describe "with ValueBoard" do
    it "shows the inputs the board used and drops later games played" do
      settings = {game: "fhl", size: 1, roster_slots: {"C" => 1}}
      blended = [DraftTools::ProjectionBlend::Blended.new(player_id: 1, full_name: "P1", season: 2025,
        projected_points: 100.0, components: {projection: 100.0, 1 => 90.0, 2 => 80.0}, weights: {}, sources: {})]
      history = [season(1, 2024, 0), season(1, 2023, 0), season(1, 2025, 0)]
      result = DraftTools::ValueBoard.new(settings).build(blended, eligibility: {1 => %w[C]}, history: history,
        as_of: as_of)
      expect(result.rows.first.games_played.keys).not_to include(2025)
      expect(result.inputs.to_h).to eq(date: Date.new(2025, 9, 15), season: 2025, history_seasons: [2023, 2024],
        projection_season: 2025, projection_source: :espn_preseason)
    end

    it "has no inputs without a date" do
      settings = {game: "fhl", size: 1, roster_slots: {"C" => 1}}
      blended = [DraftTools::ProjectionBlend::Blended.new(player_id: 1, full_name: "P1", season: 2025,
        projected_points: 100.0, components: {projection: 100.0}, weights: {}, sources: {})]
      expect(DraftTools::ValueBoard.new(settings).build(blended, eligibility: {1 => %w[C]}).inputs).to be_nil
    end
  end
end
