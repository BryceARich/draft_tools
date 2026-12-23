# frozen_string_literal: true

require_relative "../../lib/draft_tools"

RSpec.describe DraftTools::CostOfWaiting do
  it "reads the value at a fractional place down a best-first list" do
    expect(described_class.interpolate([100.0, 80.0, 60.0], 0.5)).to eq(90.0)
    expect(described_class.interpolate([100.0, 80.0, 60.0], 1.0)).to eq(80.0)
    expect(described_class.interpolate([100.0, 80.0, 60.0], 5.0)).to eq(60.0) # past the end: the last
  end

  it "costs the best value less what is expected to be left" do
    expect(described_class.cost([100.0, 80.0, 60.0], 1.0)).to eq(20.0)
    expect(described_class.cost([100.0, 80.0], 0.0)).to eq(0.0)
  end

  it "shares the next picks by recent picks and by the demand still open" do
    share = described_class.takes_share(recent: %w[C C D D], taken: %w[C C D D], slots: {"C" => 1, "D" => 1}, flex: {}, teams: 4)
    expect(share).to eq("C" => 0.5, "D" => 0.5)
    run = described_class.takes_share(recent: %w[C C C C], taken: %w[C C C C], slots: {"C" => 1, "D" => 1}, flex: {}, teams: 4)
    expect(run["C"]).to eq(0.5 * 1.0 + 0.5 * 0.0) # every centre slot is taken, so only the run counts
    expect(run["D"]).to eq(0.5 * 0.0 + 0.5 * 1.0)
  end

  it "splits a flex slot's demand among the positions it takes" do
    share = described_class.takes_share(recent: [], taken: [], slots: {"C" => 1, "UTIL" => 1}, flex: {"UTIL" => %w[C D]}, teams: 2)
    expect(share["C"]).to be_within(1e-9).of(0.75 * 0.5)
    expect(share["D"]).to be_within(1e-9).of(0.25 * 0.5)
  end
end
