# frozen_string_literal: true

require_relative "../../script/lib/hybrid_backtest"

RSpec.describe RepoTools::HybridBacktest do
  let(:report) { DraftTools::Web::DemoReviewSource.new.backtest(:hockey, 1, season: 2026) }
  let(:options) { report.backtest.options }
  let(:bt) { described_class.new(**options, shape: %i[goalies_first no_depth_defense]) }

  def picks(strategy, team = bt.team_ids.first)
    bt.run(bt.team_ids.to_h { [it, :real] }.merge(team => strategy))[team].map(&:player_id)
  end

  it "replays a demo draft with :hybrid: all real picks when the cut is past the last round" do
    bt.cut = 99
    expect(picks(:hybrid)).to eq(picks(:real))
  end

  it "is the same as :ours when the cut is before round 1" do
    bt.cut = 0
    expect(picks(:hybrid)).to eq(picks(:ours))
  end

  it "takes the real pick in the cut round" do
    bt.cut = 1
    expect(picks(:hybrid).first).to eq(picks(:real).first)
  end

  it "still refuses a strategy it does not know" do
    expect { bt.run(bt.team_ids.first => :nonsense) }.to raise_error(ArgumentError, /unknown strategy/)
  end
end
