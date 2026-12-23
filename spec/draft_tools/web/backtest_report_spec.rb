# frozen_string_literal: true

require_relative "../../../lib/draft_tools/web"

RSpec.describe DraftTools::Web::BacktestReport do
  let(:pick_class) { Struct.new(:overall_pick, :team_id, :player_id, :keeper) }
  let(:line_class) { Struct.new(:player_id, :value, :projected_points) }

  # Team 2 picks first, takes the weaker player and loses to our board; team 1 already took the better one.
  let(:backtest) do
    DraftTools::Backtest.new(picks: [pick_class.new(1, 2, 2), pick_class.new(2, 1, 1), pick_class.new(3, 1, 3), pick_class.new(4, 2, 4)],
      board: [line_class.new(1, 50.0, 300.0), line_class.new(2, 10.0, 200.0), line_class.new(3, 20.0, 250.0), line_class.new(4, 5.0, 100.0)],
      eligibility: {1 => %w[C], 2 => %w[C], 3 => %w[C], 4 => %w[C]}, points: {1 => 300, 2 => 100, 3 => 250, 4 => 50},
      starting_slots: {"C" => 2}, flex: {})
  end
  let(:report) { described_class.new(backtest, names: {}, teams: {1 => "Ice Pals"}) }

  it "lists every team in draft order with its real and board totals" do
    rows = report.team_rows
    expect(rows.map { it[:team_id] }).to eq([2, 1])
    expect(rows.map { it[:position] }).to eq([1, 2])
    expect(rows.first).to include(real: 150.0, ours: 350.0)
  end

  it "counts the teams our board beats in each room" do
    expect(report.teams_beaten(:real)).to eq(1)
    expect(report.teams_beaten(:same)).to eq(1)
  end

  it "puts a team that kept every player last, and still counts it" do
    kept = pick_class.new(0, 3, 5, true)
    picks = [pick_class.new(1, 2, 2), pick_class.new(2, 1, 1), kept]
    backtest = DraftTools::Backtest.new(picks: picks, board: [line_class.new(1, 5.0, 100.0)],
      eligibility: {1 => %w[C], 2 => %w[C], 5 => %w[C]}, points: {1 => 1, 2 => 2, 5 => 3}, starting_slots: {"C" => 1}, flex: {})
    expect(backtest.draft_positions).to eq(2 => 1, 1 => 2, 3 => 3)
  end

  it "shows the best lineup for football, where weekly lineups make players collide" do
    expect(described_class.new(backtest, names: {}, teams: {}, game: :football).lineup?).to be(true)
  end

  it "leaves the best lineup off for hockey, where nightly lineups rarely collide" do
    expect(described_class.new(backtest, names: {}, teams: {}, game: :hockey).lineup?).to be(false)
    expect(described_class.new(backtest, names: {}, teams: {}).lineup?).to be(false)
  end

  describe "counting teams beaten for football (ADR 0101)" do
    # One team: the real picks are two QBs (190 picked, 100 in the lineup); our board takes the better QB
    # then RB/WR depth, so it loses on pick total (170) and wins on the best lineup (120).
    let(:shaped) do
      DraftTools::Backtest.new(picks: [pick_class.new(1, 1, 1), pick_class.new(2, 1, 2)],
        board: [line_class.new(1, 60.0, 300.0), line_class.new(2, 50.0, 290.0), line_class.new(3, 80.0, 320.0), line_class.new(4, 10.0, 100.0)],
        eligibility: {1 => %w[QB], 2 => %w[QB], 3 => %w[QB], 4 => %w[WR]}, points: {1 => 100, 2 => 90, 3 => 120, 4 => 50},
        starting_slots: {"QB" => 1}, flex: {}, shape: [:skill_depth])
    end

    it "judges football on the best lineup" do
      report = described_class.new(shaped, names: {}, teams: {}, game: :football)
      expect(report.beaten_measure).to eq("best lineup")
      expect([report.teams_beaten(:real), report.teams_beaten(:same)]).to eq([1, 1])
    end

    it "scores the team table and the everyone line by best lineup for football, pick total for hockey" do
      football = described_class.new(shaped, names: {}, teams: {}, game: :football)
      expect(football.team_rows.first).to include(real: 100.0, ours: 120.0, same_real: 100.0, same_ours: 120.0)
      expect(football.everyone.fetch(:ours)).to eq(120.0)
      hockey = described_class.new(shaped, names: {}, teams: {}, game: :hockey)
      expect(hockey.team_rows.first).to include(real: 190.0, ours: 170.0)
      expect(hockey.everyone.fetch(:ours)).to eq(170.0)
    end

    it "keeps judging hockey on the pick total" do
      report = described_class.new(shaped, names: {}, teams: {}, game: :hockey)
      expect(report.beaten_measure).to eq("pick total")
      expect([report.teams_beaten(:real), report.teams_beaten(:same)]).to eq([0, 0])
    end
  end
end
