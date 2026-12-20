# frozen_string_literal: true

require_relative "../../../lib/draft_tools/web"

RSpec.describe DraftTools::Web::LeagueSource do
  let(:reader) { instance_double(SportsIngest::ESPN::Read::Leagues) }
  let(:built) { [] }
  let(:source) { described_class.new(reader: ->(game) { built << game && reader }) }
  let(:rows) { [{league_id: 1, name: "A", size: 10}, {league_id: 2, name: "B", size: 12}] }

  before { allow(reader).to receive(:fetch).with(season: 2027).and_return(rows) }

  it "lists a game's leagues through a fresh reader each time" do
    expect(source.leagues(:hockey, season: 2027)).to eq(rows)
    source.leagues(:hockey, season: 2027)
    expect(built).to eq(%i[hockey hockey])
  end

  it "finds one league, or nil" do
    expect(source.league(:hockey, 2, season: 2027)).to eq(rows[1])
    expect(source.league(:hockey, 3, season: 2027)).to be_nil
  end

  it "isn't a demo" do
    expect(source.demo?).to be(false)
  end

  it "builds the library's reader by default" do
    expect(SportsIngest::ESPN::Read::Leagues).to receive(:new).with(game: :football).and_return(reader)
    allow(reader).to receive(:fetch).with(season: 2026).and_return([])
    expect(described_class.new.leagues(:football, season: 2026)).to eq([])
  end
end

RSpec.describe DraftTools::Web::DemoLeagueSource do
  subject(:source) { described_class.new }

  it "serves invented leagues in the library's shape for any season" do
    leagues = source.leagues(:hockey, season: 1999)
    expect(leagues).not_to be_empty
    expect(leagues).to all(match(league_id: Integer, name: start_with("Demo "), size: Integer))
    expect(source.leagues(:football, season: 2026)).not_to be_empty
  end

  it "finds an invented league" do
    expect(source.league(:football, 2001, season: 2026)).to include(name: "Demo Gridiron League")
  end

  it "is a demo" do
    expect(source.demo?).to be(true)
  end
end
