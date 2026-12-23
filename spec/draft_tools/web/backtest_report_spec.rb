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
end
