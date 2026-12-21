# frozen_string_literal: true

require_relative "../../lib/draft_tools"

RSpec.describe DraftTools::SeasonGames do
  it "knows the NHL's short seasons and the move to 84 games" do
    expect([2012, 2019, 2020, 2025, 2026, 2030].map { described_class.for(:hockey, it) }).to eq([48, 70, 56, 82, 84, 84])
  end

  it "knows the NFL's move to 17 games" do
    expect([2020, 2021].map { described_class.for(:football, it) }).to eq([16, 17])
  end

  it "rejects an unknown game" do
    expect { described_class.for(:basketball, 2026) }.to raise_error(ArgumentError, /unknown game/)
  end
end
