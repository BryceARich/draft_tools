# frozen_string_literal: true

require_relative "../../lib/draft_tools"

RSpec.describe DraftTools::ScoringRules do
  let(:settings) do
    {game: :football, season: 2026, scoring: {3 => 0.04, 4 => 4.0, 20 => -2.0, 53 => 1.0, 89 => 0.0},
     scoring_by_slot: {"D/ST" => {89 => 5.0, 90 => 4.0}}, roster_slots: {"QB" => 1, "BE" => 7}}
  end
  let(:rules) { described_class.from_settings(settings) }

  it "names ESPN stat IDs" do
    expect(rules.scoring).to include("PY" => 0.04, "PTD" => 4.0, "INT" => -2.0, "REC" => 1.0)
    expect(rules.scoring_by_slot).to eq("D/ST" => {"PA0" => 5.0, "PA1" => 4.0})
    expect(rules.roster_slots).to eq("QB" => 1, "BE" => 7)
  end

  it "reads slot overrides before the plain points" do
    expect(rules.points("PA0", slot: "D/ST")).to eq(5.0)
    expect(rules.points("PA0")).to eq(0.0)
    expect(rules.points("RY")).to eq(0.0)
  end

  it "refuses a scored stat ID the library can't name" do
    expect { described_class.from_settings(settings.merge(scoring: {9999 => 1.0})) }
      .to raise_error(described_class::Error, /9999/)
  end

  it "round-trips through JSON" do
    again = described_class.from_json(rules.to_json)
    expect(again.to_h).to eq(rules.to_h)
    expect(again.game).to eq(:football)
  end

  it "rejects JSON without game and scoring" do
    expect { described_class.from_json("[]") }.to raise_error(described_class::Error)
    expect { described_class.from_json("{") }.to raise_error(described_class::Error)
    expect { described_class.from_json('{"game":"curling","scoring":{}}') }.to raise_error(described_class::Error)
  end

  it "compares two rule sets" do
    expect(described_class.from_json(rules.to_json).diff(rules)).to eq({})
    other = described_class.new(game: :football, scoring: rules.scoring.merge("PTD" => 6), scoring_by_slot: rules.scoring_by_slot)
    expect(other.diff(rules)).to eq("PTD" => [6.0, 4.0])
  end

  it "ignores stats scored at 0 when comparing" do
    other = described_class.new(game: :football, scoring: rules.scoring.merge("RY" => 0), scoring_by_slot: rules.scoring_by_slot)
    expect(other.diff(rules)).to eq({})
  end
end

RSpec.describe DraftTools::ScoringRules, ".from_settings scoring types" do
  def settings(type)
    {game: :hockey, scoring: {"13" => 3}, scoring_type: type}.compact
  end

  it "accepts points formats, and settings that don't say" do
    %w[H2H_POINTS TOTAL_POINTS].each { |type| expect(described_class.from_settings(settings(type)).game).to eq(:hockey) }
    expect(described_class.from_settings(settings(nil)).game).to eq(:hockey)
  end

  it "refuses categories and roto leagues" do
    %w[H2H_CATEGORY H2H_MOST_CATEGORIES ROTO].each do |type|
      expect { described_class.from_settings(settings(type)) }.to raise_error(described_class::UnsupportedFormat, /#{type}/)
    end
  end
end
