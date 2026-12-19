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

  describe ".from_scoring_system" do
    let(:tab) { {"CMP" => 0, "Y/A" => 0, "PassingYDS" => 0.04, "PassingTD" => 4, "PassingINT" => -2, "ReceivingREC" => 1} }

    it "maps tab labels to ESPN abbreviations and skips unknown zero rows" do
      from_tab = described_class.from_scoring_system(tab, game: :football, season: 2026)
      expect(from_tab.scoring).to include("PY" => 0.04, "PTD" => 4.0, "INT" => -2.0, "REC" => 1.0)
    end

    it "accepts ESPN abbreviations as labels" do
      expect(described_class.from_scoring_system({"PY" => 0.04}, game: :football).points("PY")).to eq(0.04)
    end

    it "refuses an unknown label that scores points, and non-numbers" do
      expect { described_class.from_scoring_system({"Y/A" => 1}, game: :football) }.to raise_error(described_class::Error, /Y\/A/)
      expect { described_class.from_scoring_system({"PassingYDS" => "x"}, game: :football) }.to raise_error(described_class::Error)
    end

    it "matches ESPN's rules when the tab agrees, and says where it doesn't" do
      espn = described_class.from_settings(settings.merge(scoring_by_slot: {}))
      from_tab = described_class.from_scoring_system(tab, game: :football)
      expect(from_tab.diff(espn)).to eq({})
      off = described_class.from_scoring_system(tab.merge("PassingTD" => 6), game: :football)
      expect(off.diff(espn)).to eq("PTD" => [6.0, 4.0])
    end
  end
end
