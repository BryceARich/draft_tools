# frozen_string_literal: true

require_relative "../../../lib/draft_tools/web"

RSpec.describe DraftTools::Web::Season do
  {
    [:hockey, Date.new(2026, 6, 30)] => 2026,
    [:hockey, Date.new(2026, 7, 1)] => 2027,
    [:hockey, Date.new(2026, 12, 20)] => 2027,
    [:football, Date.new(2027, 2, 28)] => 2026,
    [:football, Date.new(2027, 3, 1)] => 2027,
    [:football, Date.new(2026, 12, 20)] => 2026
  }.each do |(game, day), season|
    it "is #{season} for #{game} on #{day}" do
      expect(described_class.current(game, day)).to eq(season)
    end
  end
end
