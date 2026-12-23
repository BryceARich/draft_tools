# frozen_string_literal: true

require "tmpdir"
require_relative "../../lib/draft_tools"

RSpec.describe DraftTools::LiveDraft do
  def player(id, slots, projected, value)
    DraftTools::DraftSnapshot::Player.new(player_id: id, name: "P#{id}", slots: slots, projected_points: projected, value: value)
  end

  # Three teams, each starts a C and a D and has no bench: two rounds.
  let(:players) do
    [player(1, %w[C], 300.0, 90.0), player(2, %w[C], 280.0, 70.0), player(3, %w[C], 260.0, 50.0),
      player(4, %w[D], 200.0, 60.0), player(5, %w[D], 190.0, 40.0), player(6, %w[D], 150.0, 10.0),
      player(7, %w[C], 100.0, 1.0)]
  end
  let(:snapshot) do
    DraftTools::DraftSnapshot.new(game: :hockey, season: 2027, my_team_id: 2, starting_slots: {"C" => 1, "D" => 1},
      teams: [{id: 1, name: "A"}, {id: 2, name: "B"}, {id: 3, name: "C"}], players: players)
  end
  let(:draft) { described_class.new(snapshot) }

  it "orders the board by value and runs a snake draft" do
    expect(draft.best_available(2).map(&:player_id)).to eq([1, 2])
    order = 6.times.map { draft.on_the_clock.tap { draft.pick(draft.available.first.player_id) } }
    expect(order).to eq([1, 2, 3, 3, 2, 1])
    expect(draft).to be_done
    expect(draft.on_the_clock).to be_nil
  end

  it "follows the snapshot's draft order, snaked, not the team list's" do
    ordered = snapshot.with_order([3, 1, 2], source: :espn)
    live = described_class.new(ordered)
    order = 6.times.map { live.on_the_clock.tap { live.pick(live.available.first.player_id) } }
    expect(order).to eq([3, 1, 2, 2, 1, 3])
    expect(snapshot.order).to eq([1, 2, 3]) # no order set: the team list's
    expect(ordered.order_source).to eq(:espn)
  end

  it "keeps its order through a save and load, and refuses an order that isn't every team once" do
    ordered = snapshot.with_order([2, 3, 1], source: :randomized, at: Time.utc(2026, 12, 23, 6))
    loaded = DraftTools::DraftSnapshot.from_h(JSON.parse(JSON.generate(ordered.to_h), symbolize_names: true))
    expect([loaded.order, loaded.order_source, loaded.order_at]).to eq([[2, 3, 1], :randomized, "2026-12-23T06:00:00Z"])
    expect(DraftTools::DraftSnapshot.from_h(JSON.parse(JSON.generate(snapshot.to_h), symbolize_names: true)).order_source).to eq(:team_list)
    expect { snapshot.with_order([1, 2], source: :espn) }.to raise_error(ArgumentError, /every team once/)
  end

  it "drops a saved order that doesn't list the league's teams once each" do
    data = JSON.parse(JSON.generate(snapshot.with_order([3, 1, 2], source: :espn).to_h), symbolize_names: true)
    bad = DraftTools::DraftSnapshot.from_h(data.merge(draft_order: [1, 2, 9], espn_order: [1, 2]))
    expect([bad.order, bad.order_source, bad.espn_order]).to eq([[1, 2, 3], :team_list, nil])
  end

  it "removes taken players and lets a pick be taken back" do
    draft.pick(1)
    expect(draft.available.map(&:player_id)).not_to include(1)
    expect(draft.undo.player_id).to eq(1)
    expect(draft.available.first.player_id).to eq(1)
    expect(draft.undo).to be_nil
  end

  it "refuses a taken player, an unknown one and a pick after the end" do
    draft.pick(1)
    expect { draft.pick(1) }.to raise_error(ArgumentError, /already taken/)
    expect { draft.pick(999) }.to raise_error(ArgumentError, /no such player/)
  end

  it "shows the best left for each slot a team still needs" do
    draft.pick(1)
    draft.pick(2)
    draft.pick(4) # team 3 takes a D
    best = draft.best_for_open_slots(3)
    expect(best.keys).to eq(%w[C])
    expect(best["C"].map(&:player_id)).to eq([3, 7])
  end

  describe "#by_position" do
    it "makes a column per starting position, best take first, and reorders after picks" do
      cols = draft.by_position(2)
      expect(cols.map(&:slot)).to eq(%w[C D])
      expect(cols.first.players.map(&:player_id)).to eq([1, 2])
      draft.pick(1)
      draft.pick(2)
      draft.pick(3) # the three best centres are gone: C's best is now worth 1, D's 60
      expect(draft.by_position(2).map(&:slot)).to eq(%w[D C])
    end

    it "puts a position with nobody left last" do
      snap = DraftTools::DraftSnapshot.new(game: :hockey, season: 2027, starting_slots: {"D" => 1, "C" => 1},
        teams: [{id: 1, name: "A"}, {id: 2, name: "B"}], players: [player(1, %w[C], 1.0, 5.0)])
      cols = described_class.new(snap).by_position
      expect(cols.map(&:slot)).to eq(%w[C D])
      expect(cols.last.players).to be_empty
    end

    it "marks a position the team can no longer use, and keeps it" do
      draft.pick(1)
      draft.pick(2)
      draft.pick(3) # team 3 takes a C
      cols = draft.by_position(3, team_id: 3).to_h { [it.slot, it.open] }
      expect(cols).to eq("C" => false, "D" => true)
    end

    it "lists flex players under their positions and leaves the flex slot out" do
      flex = DraftTools::DraftSnapshot.new(game: :hockey, season: 2027, starting_slots: {"C" => 1, "D" => 1, "UTIL" => 1},
        flex: {"UTIL" => %w[C D]}, teams: [{id: 1, name: "A"}, {id: 2, name: "B"}],
        players: [player(1, %w[C UTIL], 1.0, 5.0), player(2, %w[D UTIL], 1.0, 3.0)])
      live = described_class.new(flex)
      live.pick(1)
      live.pick(2)
      cols = live.by_position(3, team_id: 1).to_h { [it.slot, it.open] }
      expect(cols.keys).to contain_exactly("C", "D")
      expect(cols.values).to all(be(true)) # team 1 filled C, but its open UTIL still takes either
    end
  end

  it "fills positions before a flex slot" do
    flex = DraftTools::DraftSnapshot.new(game: :hockey, season: 2027, starting_slots: {"C" => 1, "UTIL" => 1},
      flex: {"UTIL" => %w[C D]}, teams: [{id: 1, name: "A"}, {id: 2, name: "B"}],
      players: [player(1, %w[C UTIL], 1.0, 1.0), player(2, %w[C UTIL], 1.0, 1.0)])
    live = described_class.new(flex)
    live.pick(1)
    expect(live.open_slots(1)).to eq(%w[UTIL])
  end

  it "makes picks for the other teams until the user is on the clock" do
    made = draft.auto_until_turn(team_id: 2)
    expect(made.map(&:team_id)).to eq([1])
    expect(draft.on_the_clock).to eq(2)
    expect { draft.auto_until_turn(team_id: 2, strategy: :magic) }.to raise_error(ArgumentError)
  end

  it "has the opponents fill needs when using our board" do
    draft.pick(1)
    draft.pick(2)
    draft.pick(3) # team 3 has a C
    draft.auto_until_turn(team_id: 99, strategy: :ours)
    taken_by_3 = draft.roster(3)
    expect(draft.snapshot.players.select { taken_by_3.include?(it.player_id) }.flat_map(&:slots)).to include("D")
  end

  it "keeps keepers on their teams and off the board" do
    kept = DraftTools::DraftSnapshot.new(game: :hockey, season: 2027, starting_slots: {"C" => 1, "D" => 1},
      teams: [{id: 1, name: "A"}, {id: 2, name: "B"}], players: players, keepers: [{team_id: 2, player_id: 1}])
    live = described_class.new(kept)
    expect(live.available.map(&:player_id)).not_to include(1)
    expect(live.roster(2)).to eq([1])
    expect(live.open_slots(2)).to eq(%w[D])
  end
end

RSpec.describe DraftTools::DraftSnapshot do
  let(:snapshot) do
    described_class.new(game: :hockey, season: 2027, starting_slots: {"C" => 1}, teams: [{id: 1, name: "A"}],
      players: [described_class::Player.new(player_id: 1, name: "X", slots: %w[C], projected_points: 1.0, value: 2.0)])
  end

  it "saves and loads outside a repo" do
    Dir.mktmpdir do |dir|
      path = snapshot.save(File.join(dir, "nested", "s.json"))
      loaded = described_class.load(path)
      expect(loaded.players.first.name).to eq("X")
      expect(loaded.starting_slots).to eq("C" => 1)
      expect(loaded.rounds).to eq(1)
    end
  end

  it "refuses to write inside a git working tree" do
    Dir.mktmpdir do |dir|
      system("git", "init", "-q", dir)
      expect { snapshot.save(File.join(dir, "s.json")) }.to raise_error(described_class::InsideRepo)
    end
  end

  it "treats a missing git as unsafe and leaves no folder behind" do
    Dir.mktmpdir do |dir|
      target = File.join(dir, "new", "s.json")
      allow(snapshot).to receive(:system).and_return(nil)
      expect { snapshot.save(target) }.to raise_error(described_class::InsideRepo)
      expect(Dir.exist?(File.dirname(target))).to be(false)
    end
  end
end
