# frozen_string_literal: true

require_relative "../../../lib/draft_tools/web"

RSpec.describe DraftTools::Web::DemoReviewSource do
  let(:source) { described_class.new }

  it "serves an invented, completed draft with the user's team marked" do
    review = source.review(:hockey, 1001, season: 2026, current: false)
    expect(review).to be_drafted
    expect(review.rows.size).to be > 20
    expect(review.rows.count(&:mine)).to be > 0
    expect(review.rows.count(&:keeper)).to eq(2)
  end

  it "has goalies with roles, and a pick it can't name" do
    rows = source.review(:hockey, 1001, season: 2026, current: false).rows
    expect(rows.filter_map(&:goalie_role)).not_to be_empty
    expect(rows.last.player_name).to start_with("ESPN player #")
  end

  it "shows a third of each number, and no flags, for the current season" do
    full = source.review(:hockey, 1001, season: 2026, current: false).rows.first
    now = source.review(:hockey, 1001, season: 2027, current: true).rows.first
    expect(now.games_played).to eq((full.games_played / 3.0).round)
    expect(now.missed_time).to be_nil
  end

  it "has no history before its first season" do
    expect { source.review(:hockey, 1001, season: 2024, current: false) }.to raise_error(SportsIngest::NotFound)
  end

  it "is a demo" do
    expect(source.demo?).to be(true)
  end
end
