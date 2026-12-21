# frozen_string_literal: true

require_relative "../../lib/draft_tools"

RSpec.describe DraftTools::Backtest do
  Pick = Struct.new(:overall_pick, :team_id, :player_id, :keeper)
  Line = Struct.new(:player_id, :value, :projected_points)

  # An invented two-team league that starts a C and a D each. Players 1-3 are centres, 4-6 defence.
  let(:eligibility) { {1 => %w[C], 2 => %w[C], 3 => %w[C], 4 => %w[D], 5 => %w[D], 6 => %w[D]} }
  let(:board) do
    [Line.new(1, 50.0, 300.0), Line.new(2, 40.0, 280.0), Line.new(3, 10.0, 200.0),
      Line.new(4, 30.0, 150.0), Line.new(5, 20.0, 140.0), Line.new(6, 5.0, 100.0)]
  end
  # What each did that season: the board's order held, except 3 blew up and 6 did well.
  let(:points) { {1 => 300, 2 => 280, 3 => 500, 4 => 150, 5 => 140, 6 => 160} }
  # Team 1 takes 1 then 2 (two centres); team 2 takes 3 then 4.
  let(:picks) { [Pick.new(1, 1, 1), Pick.new(2, 2, 3), Pick.new(3, 2, 4), Pick.new(4, 1, 2)] }
  let(:backtest) do
    described_class.new(picks: picks, board: board, eligibility: eligibility, points: points,
      starting_slots: {"C" => 1, "D" => 1}, flex: {})
  end

  def players(run, team)
    run.fetch(team).map(&:player_id)
  end

  it "replays the real draft when everyone uses +:real+" do
    run = backtest.run(:real)
    expect(players(run, 1)).to eq([1, 2])
    expect(players(run, 2)).to eq([3, 4])
    expect(backtest.total(run.fetch(2))).to eq(650.0)
  end

  it "takes the best value for a slot the team still needs, then the next open slot" do
    run = backtest.run(1 => :ours)
    # Pick 1: best value is player 1 (C). By pick 4 team 1 needs a D; player 4 is gone, so 5.
    expect(players(run, 1)).to eq([1, 5])
  end

  it "takes the best overall when no open slot has anyone left" do
    only_centres = described_class.new(picks: [Pick.new(1, 1, 3), Pick.new(2, 1, 1)], board: board.first(3),
      eligibility: eligibility, points: points, starting_slots: {"C" => 1}, flex: {})
    expect(players(only_centres.run(:ours), 1)).to eq([1, 2])
  end

  it "ignores slots for +:best_overall+ and takes the earliest drafted for +:highest_drafted+" do
    expect(players(backtest.run(1 => :best_overall), 1)).to eq([1, 2])
    # Team 2's turns come second and third; the earliest-drafted players left are 3 and then 4.
    expect(players(backtest.run(2 => :highest_drafted), 2)).to eq([3, 4])
  end

  it "makes a team fall back to the earliest drafted when the player it really took is gone" do
    run = backtest.run(2 => :ours)
    # Team 2 takes 2 and 4 by the board, so team 1's real pick of 2 is gone: it takes the earliest drafted left, 3.
    expect(players(run, 2)).to eq([2, 4])
    expect(players(run, 1)).to eq([1, 3])
  end

  it "leaves keepers in place and out of every total" do
    kept = [Pick.new(1, 1, 3, true), *picks.drop(1)]
    run = described_class.new(picks: kept, board: board, eligibility: eligibility, points: points,
      starting_slots: {"C" => 1, "D" => 1}, flex: {}).run(:ours)
    expect(run.fetch(1).first.keeper).to be(true)
    expect(backtest.total(run.fetch(1))).to eq(run.fetch(1).last.points)
    expect(run.values.flatten.map(&:player_id).uniq.size).to eq(4)
  end

  it "adds each strategy across the league, one team at a time" do
    summary = backtest.league_summary(%i[real ours])
    expect(summary[:totals][:real]).to eq(300 + 280 + 500 + 150)
    expect(summary[:by_team][:ours].keys).to eq([1, 2])
    expect(summary[:totals][:ours]).to be > 0
  end

  it "runs everyone on one strategy so every player is taken once" do
    result = backtest.everyone(:ours)
    expect(result[:totals].keys).to eq([1, 2])
    expect(result[:league]).to eq(result[:totals].values.sum)
  end

  it "shows the best left at each real pick, by slot" do
    views = backtest.pick_views
    expect(views.first.best_overall).to eq(1)
    expect(views[1].best_by_slot).to eq("C" => 2, "D" => 4)
    expect(views[1].points[:taken]).to eq(500.0)
    expect(views.last.best_by_slot.keys).to eq(["D"])
  end

  it "rejects an unknown strategy" do
    expect { backtest.run(:magic) }.to raise_error(ArgumentError)
  end
end

RSpec.describe DraftTools::Backtest, "keepers and small pools" do
  Pick2 = Struct.new(:overall_pick, :team_id, :player_id, :keeper)
  Line2 = Struct.new(:player_id, :value, :projected_points)

  let(:board) { [Line2.new(1, 50.0, 300.0), Line2.new(2, 40.0, 280.0)] }

  def backtest(picks)
    described_class.new(picks: picks, board: board, eligibility: {1 => %w[C], 2 => %w[C]}, points: {1 => 10, 2 => 5},
      starting_slots: {"C" => 1}, flex: {})
  end

  it "never lets a replay take a player kept later in the draft" do
    run = backtest([Pick2.new(1, 1, 2), Pick2.new(2, 2, 1, true)]).run(:ours)
        expect(run.fetch(1).map(&:player_id)).to eq([2])
  end

  it "skips a pick when nobody is left" do
    run = backtest([Pick2.new(1, 1, 1), Pick2.new(2, 2, 2), Pick2.new(3, 1, 2)]).run(:highest_drafted)
    expect(run.fetch(1).map(&:player_id)).to eq([1])
  end
end

RSpec.describe DraftTools::Backtest, "totals without missed time" do
  P = Struct.new(:overall_pick, :team_id, :player_id, :keeper)
  L = Struct.new(:player_id, :value, :projected_points)

  let(:board) { [L.new(1, 5.0, 100.0), L.new(2, 4.0, 90.0), L.new(3, 3.0, 80.0)] }
  let(:picks) { [P.new(1, 1, 1), P.new(2, 1, 2), P.new(3, 1, 3)] }
  let(:backtest) do
    described_class.new(picks: picks, board: board, eligibility: {1 => %w[C], 2 => %w[C], 3 => %w[G]},
      points: {1 => 100, 2 => 90, 3 => 80}, starting_slots: {"C" => 2, "G" => 1}, flex: {},
      games: {1 => 82, 2 => 50, 3 => 30}, season_games: 82)
  end

  it "leaves out a skater under 80% of the season and a goalie under 80% of a starter's" do
    expect(backtest.healthy?(1)).to be(true)
    expect(backtest.healthy?(2)).to be(false) # 50 of 82
    expect(backtest.healthy?(3)).to be(false) # 30 of a goalie's 39.4
    run = backtest.run(:real)
    expect(backtest.total(run.fetch(1))).to eq(270.0)
    expect(backtest.total(run.fetch(1), healthy: true)).to eq(100.0)
  end

  it "counts a player with no games known as healthy" do
    expect(backtest.healthy?(99)).to be(true)
  end
end

RSpec.describe DraftTools::Backtest, "opponent modes and custom strategies" do
  OPick = Struct.new(:overall_pick, :team_id, :player_id, :keeper)
  OLine = Struct.new(:player_id, :value, :projected_points)

  let(:eligibility) { {1 => %w[C], 2 => %w[C], 3 => %w[C], 4 => %w[D], 5 => %w[D], 6 => %w[D]} }
  let(:board) do
    [OLine.new(1, 50.0, 300.0), OLine.new(2, 40.0, 280.0), OLine.new(3, 10.0, 200.0),
      OLine.new(4, 30.0, 150.0), OLine.new(5, 20.0, 140.0), OLine.new(6, 5.0, 100.0)]
  end
  let(:points) { {1 => 300, 2 => 280, 3 => 500, 4 => 150, 5 => 140, 6 => 160} }
  let(:picks) { [OPick.new(1, 1, 1), OPick.new(2, 2, 3), OPick.new(3, 2, 4), OPick.new(4, 1, 2)] }

  def build(**extra)
    described_class.new(picks: picks, board: board, eligibility: eligibility, points: points,
      starting_slots: {"C" => 1, "D" => 1}, flex: {}, **extra)
  end

  it "runs each opponent mode with every other team drafting that way" do
    result = build.against_opponents(%i[real], %i[ours highest_drafted])
    expect(result.keys).to eq(%i[ours highest_drafted])
    # Team 1 really takes 1 then 2. Against opponents who use our board team 2 takes 2 at pick 2,
    # so team 1's real second pick is gone and it falls back to the earliest drafted left (3).
    expect(build.run({1 => :real, 2 => :ours}).fetch(1).map(&:player_id)).to eq([1, 3])
    expect(result[:ours][:by_team][:real].keys).to eq([1, 2])
  end

  it "reports each draft position's total when everyone uses a strategy" do
    result = build.everyone(:ours)
    expect(result[:by_position].keys).to eq([1, 2])
    expect(result[:by_position].values).to eq(result[:totals].values_at(*build.draft_order))
    expect(result[:by_position].values.sum).to eq(result[:league])
  end

  it "takes the player a custom strategy names, with the state of the draft" do
    seen = nil
    custom = {tiers: ->(ctx) { seen ||= ctx; ctx.left.map(&:player_id).max }}
    run = build(custom: custom).run(1 => :tiers)
    expect(run.fetch(1).map(&:player_id)).to eq([6, 5])
    expect(seen.open_slots).to match_array(%w[C D])
    expect(seen.roster).to eq([])
  end

  it "falls back to the best overall when a custom strategy names no one or someone taken" do
    custom = {lost: ->(_) { 99 }}
    expect(build(custom: custom).run(1 => :lost).fetch(1).map(&:player_id)).to eq([1, 2])
  end

  it "refuses a custom name that is already built in" do
    expect { build(custom: {ours: ->(_) {}}) }.to raise_error(ArgumentError, /already built in/)
  end

  it "accepts a custom strategy for a team and lists it" do
    expect(build(custom: {tiers: ->(_) {}}).available_strategies).to include(:tiers)
  end
end
