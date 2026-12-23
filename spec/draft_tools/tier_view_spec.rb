# frozen_string_literal: true

require_relative "../../lib/draft_tools"

RSpec.describe DraftTools::TierView do
  def player(id, slots, value)
    DraftTools::DraftSnapshot::Player.new(player_id: id, name: "P#{id}", slots: slots, projected_points: value, value: value)
  end

  # Centres 100, 98, 96, then a cliff to 60, 58; defence a smooth slope. Two teams, one C and one D each.
  let(:players) do
    [player(1, %w[C], 100.0), player(2, %w[C], 98.0), player(3, %w[C], 96.0), player(4, %w[C], 60.0), player(5, %w[C], 58.0),
      player(11, %w[D], 50.0), player(12, %w[D], 45.0), player(13, %w[D], 40.0), player(14, %w[D], 35.0)]
  end
  let(:snapshot) do
    DraftTools::DraftSnapshot.new(game: :hockey, season: 2027, my_team_id: 2, starting_slots: {"C" => 1, "D" => 1},
      teams: [{id: 1, name: "A"}, {id: 2, name: "B"}], players: players)
  end
  let(:draft) { DraftTools::LiveDraft.new(snapshot) }

  it "groups a position into tiers at a big drop, and marks the last before it" do
    view = described_class.new(draft)
    expect([1, 2, 3, 4, 5].map { view.for("C", it).tier }).to eq([1, 1, 1, 2, 2])
    expect(view.for("C", 3).edge).to be(true)
    expect(view.for("C", 3).drop).to eq(36.0)
    expect(view.for("C", 2).edge).to be(false)
  end

  it "finds no tiers in an even slope" do
    view = described_class.new(draft)
    expect([11, 12, 13, 14].map { view.for("D", it).tier }.uniq).to eq([1])
    expect([11, 12, 13, 14].map { view.for("D", it).edge }).to all(be(false))
  end

  it "moves as picks are made: a taken player leaves, and a tier can end sooner" do
    draft.pick(1)
    draft.pick(2)
    draft.pick(3)
    view = described_class.new(draft)
    expect(view.for("C", 1)).to be_nil
    expect(view.for("C", 4).tier).to eq(1)
  end

  it "knows nothing of a position without a starting slot" do
    expect(described_class.new(draft).for("G", 1)).to be_nil
  end

  it "shades a flex player under the position he is listed under" do
    flex = DraftTools::DraftSnapshot.new(game: :hockey, season: 2027, starting_slots: {"C" => 1, "UTIL" => 1}, flex: {"UTIL" => %w[C D]},
      teams: [{id: 1, name: "A"}, {id: 2, name: "B"}], players: [player(1, %w[C UTIL], 90.0), player(2, %w[D UTIL], 80.0)])
    view = described_class.new(DraftTools::LiveDraft.new(flex))
    expect(view.position_of(flex.players.find { it.player_id == 2 })).to be_nil # D has no slot of its own; only UTIL
    expect(view.for("C", 1).tier).to eq(1)
    expect(view.for("UTIL", 1)).to be_nil
  end

  describe "the cost of waiting" do
    it "is the best value less what is expected left at the team's next turn" do
      draft.pick(1) # team 1 takes a centre; team 2 is on the clock, and picks again right after (snake)
      view = described_class.new(draft, team_id: 2)
      wait = view.waiting["C"]
      expect(wait.picks).to eq(0) # team 2 picks twice in a row: nothing goes between its two picks
      expect(wait.cost).to eq(0.0)
    end

    it "is positive when the room is about to take from a thin position" do
      view = described_class.new(draft, team_id: 1) # team 1 is on the clock; team 2 picks twice before its next turn
      wait = view.waiting["C"]
      expect(wait.picks).to eq(2)
      expect(wait.best).to eq(100.0)
      expect(wait.cost).to be > 0
      expect(wait.expected).to be < wait.best
    end

    it "previews the wait from a pick when the team isn't on the clock" do
      draft.pick(1)
      draft.pick(2)
      view = described_class.new(draft, team_id: 1)
      expect(view.waiting["C"].picks).to eq(1) # team 1 picks next in a snake: 0 or 1 pick between
    end

    it "has none without a team, or when the team has no turn left" do
      expect(described_class.new(draft).waiting).to eq({})
      players.size.times { draft.pick(draft.available.first.player_id) unless draft.done? }
      expect(described_class.new(draft, team_id: 1).waiting).to eq({})
    end
  end
end
