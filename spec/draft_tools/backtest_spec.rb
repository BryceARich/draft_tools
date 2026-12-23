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

  it "makes a team fall back to the earliest drafted when the player it really took is gone, with +displaced: :earliest+" do
    earliest = described_class.new(picks: picks, board: board, eligibility: eligibility, points: points,
      starting_slots: {"C" => 1, "D" => 1}, flex: {}, displaced: :earliest)
    run = earliest.run(2 => :ours)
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

  describe "position limits" do
    # The same league, but a roster may hold only one centre though two centre slots start.
    let(:limited) do
      described_class.new(picks: picks, board: board, eligibility: eligibility, points: points,
        starting_slots: {"C" => 2, "D" => 1}, flex: {}, position_limits: {"C" => 1})
    end

    it "never takes a player whose position is full, even for an open slot" do
      expect(players(limited.run(1 => :ours), 1)).to eq([1, 5])
    end

    it "applies to the +:best_overall+ and +:highest_drafted+ strategies too" do
      expect(players(limited.run(1 => :best_overall), 1)).to eq([1, 5])
      expect(players(limited.run(1 => :highest_drafted), 1)).to eq([1]) # only the full centre was left to take
    end

    it "counts keepers toward the limit" do
      kept = [Pick.new(1, 1, 1, true), Pick.new(2, 2, 3), Pick.new(3, 2, 4), Pick.new(4, 1, 2)]
      backtest = described_class.new(picks: kept, board: board, eligibility: eligibility, points: points,
        starting_slots: {"C" => 2, "D" => 1}, flex: {}, position_limits: {"C" => 1})
      expect(players(backtest.run(1 => :ours), 1)).to eq([1, 5])
    end

    it "counts a keeper before his own pick comes up" do
      late_keeper = [Pick.new(1, 2, 3), Pick.new(2, 1, 1), Pick.new(3, 1, 4), Pick.new(4, 1, 2, true)]
      backtest = described_class.new(picks: late_keeper, board: board, eligibility: eligibility, points: points,
        starting_slots: {"C" => 2, "D" => 1}, flex: {}, position_limits: {"C" => 1})
      # Team 1 keeps centre 2 (at pick 4), so it is full of centres at pick 2 and takes a defenceman.
      expect(players(backtest.run(1 => :ours), 1)).to eq([4, 5, 2])
    end

    it "ignores the bench, reserve and flex slots ESPN lists in a player's eligibility" do
      espn = {1 => %w[G BE IR], 2 => %w[G BE IR], 3 => %w[G BE IR], 4 => %w[C F UTIL BE IR]}
      b = [Line.new(1, 50.0, 300.0), Line.new(2, 40.0, 280.0), Line.new(3, 30.0, 200.0), Line.new(4, 5.0, 100.0)]
      pks = [Pick.new(1, 1, 1), Pick.new(2, 2, 4), Pick.new(3, 1, 2), Pick.new(4, 2, 3), Pick.new(5, 1, 3)]
      backtest = described_class.new(picks: pks, board: b, eligibility: espn, points: {}, starting_slots: {"G" => 1},
        flex: {"F" => %w[C], "UTIL" => %w[C G]}, position_limits: {"G" => 2})
      # Team 1 holds two goalies, so the third is out of reach though the bench takes anyone.
      expect(players(backtest.run(1 => :ours), 1)).to eq([1, 2])
    end

    it "counts a player eligible at two positions at one that has room" do
      multi = {1 => %w[C], 2 => %w[C W], 3 => %w[W], 4 => %w[D]}
      b = [Line.new(1, 50.0, 300.0), Line.new(2, 40.0, 280.0), Line.new(3, 30.0, 200.0), Line.new(4, 5.0, 100.0)]
      pks = [Pick.new(1, 1, 1), Pick.new(2, 2, 4), Pick.new(3, 2, 3), Pick.new(4, 1, 3)]
      backtest = described_class.new(picks: pks, board: b, eligibility: multi, points: {}, starting_slots: {"C" => 1, "W" => 1},
        flex: {}, position_limits: {"C" => 1, "W" => 1})
      # Team 1 holds the centre; the centre-winger fits as its winger, then nobody fits.
      expect(players(backtest.run(1 => :ours), 1)).to eq([1, 2])
    end

    it "leaves the real picks alone" do
      expect(players(limited.run(:real), 1)).to eq([1, 2])
    end

    it "keeps full positions out of the pick view's suggestions" do
      view = limited.pick_views.last # team 1's second pick, after it holds a centre
      expect(view.best_overall).to eq(5)
      expect(view.best_by_slot).not_to have_key("C")
    end

    it "ignores a limit of zero and no limits at all" do
      free = described_class.new(picks: picks, board: board, eligibility: eligibility, points: points,
        starting_slots: {"C" => 2, "D" => 1}, flex: {}, position_limits: {"C" => 0})
      expect(players(free.run(1 => :ours), 1)).to eq([1, 2])
    end
  end

  describe "displaced picks" do
    # Team 1 really takes 3 then 2; team 2 really takes 1 then 4. With team 1 on +:ours+ taking 1 first,
    # team 2's real pick of 1 is gone, and it needs a centre and a defence.
    let(:picks) { [Pick.new(1, 1, 3), Pick.new(2, 2, 1), Pick.new(3, 2, 4), Pick.new(4, 1, 2)] }

    def team2(displaced)
      described_class.new(picks: picks, board: board, eligibility: eligibility, points: points,
        starting_slots: {"C" => 1, "D" => 1}, flex: {}, displaced: displaced).run(1 => :ours).fetch(2).map(&:player_id)
    end

    it "takes the board's best player for a needed slot by default" do
      expect(described_class.new(picks: picks, board: board, eligibility: eligibility, points: points,
        starting_slots: {"C" => 1, "D" => 1}, flex: {}).run(1 => :ours).fetch(2).map(&:player_id)).to eq([2, 4])
      expect(team2(:board)).to eq([2, 4])
    end

    it "takes the best projection with +:projection+" do
      expect(team2(:projection)).to eq([2, 4])
    end

    it "takes the earliest drafted player left with +:earliest+, as earlier versions did" do
      expect(team2(:earliest)).to eq([3, 4])
    end

    describe "same_kind" do
      # Team 1 (ours) takes the defenceman 4 first (best value), so team 2 loses the one it wanted.
      let(:d_first) { [Line.new(4, 60.0, 150.0), Line.new(1, 50.0, 300.0), Line.new(2, 40.0, 280.0), Line.new(5, 20.0, 140.0)] }
      let(:swapped) { [Pick.new(1, 1, 3), Pick.new(2, 2, 4), Pick.new(3, 2, 1), Pick.new(4, 1, 2)] }

      def second_team(displaced:, same_kind:)
        described_class.new(picks: swapped, board: d_first, eligibility: eligibility, points: points,
          starting_slots: {"C" => 1, "D" => 1}, flex: {}, displaced: displaced, same_kind: same_kind)
          .run(1 => :ours).fetch(2).map(&:player_id).first
      end

      it "takes a defenceman for a lost defenceman, with each ranking" do
        expect(second_team(displaced: :board, same_kind: true)).to eq(5)
        expect(second_team(displaced: :projection, same_kind: true)).to eq(5)
        expect(second_team(displaced: :earliest, same_kind: true)).to eq(5)
      end

      it "takes what the ranking says without it" do
        expect(second_team(displaced: :board, same_kind: false)).to eq(1) # the best need left, a centre
        expect(second_team(displaced: :projection, same_kind: false)).to eq(1)
        expect(second_team(displaced: :earliest, same_kind: false)).to eq(1) # earliest drafted left
      end

      it "drops the restriction when none of that kind is left" do
        only_c = [Line.new(4, 60.0, 150.0), Line.new(2, 40.0, 280.0)]
        bt = described_class.new(picks: [Pick.new(1, 1, 3), Pick.new(2, 2, 4), Pick.new(3, 2, 1), Pick.new(4, 1, 2)],
          board: only_c, eligibility: eligibility, points: points, starting_slots: {"C" => 1, "D" => 1}, flex: {},
          same_kind: true)
        expect(bt.run(1 => :ours).fetch(2).map(&:player_id).first).to eq(2)
      end
    end

    it "keeps a defenseman a defenseman and lets a forward be any forward, with hockey's own flex slots" do
      e = {1 => %w[C F UTIL], 2 => %w[LW F UTIL], 3 => %w[D UTIL], 4 => %w[D UTIL]}
      b = [Line.new(3, 60.0, 150.0), Line.new(1, 50.0, 300.0), Line.new(2, 40.0, 280.0), Line.new(4, 20.0, 140.0)]
      pks = [Pick.new(1, 1, 3), Pick.new(2, 2, 3), Pick.new(3, 3, 1), Pick.new(4, 1, 1), Pick.new(5, 2, 4), Pick.new(6, 3, 2)]
      bt = described_class.new(picks: pks, board: b, eligibility: e, points: {}, starting_slots: {"D" => 1, "F" => 1},
        same_kind: true)
      expect(bt.run(1 => :ours).fetch(2).first.player_id).to eq(4) # a defenceman, though centre 1 and wing 2 are better
    end

    it "treats a wanted player with no position as any kind" do
      e = {1 => %w[BE], 2 => %w[C], 3 => %w[D]}
      b = [Line.new(1, 50.0, 10.0), Line.new(2, 40.0, 200.0), Line.new(3, 30.0, 150.0)]
      pks = [Pick.new(1, 1, 2), Pick.new(2, 2, 1), Pick.new(3, 1, 3)]
      bt = described_class.new(picks: pks, board: b, eligibility: e, points: {}, starting_slots: {"G" => 1},
        flex: {}, same_kind: true)
      expect(bt.run(1 => :ours).fetch(2).first.player_id).to eq(2)
    end

    it "rejects an unknown rule" do
      expect { team2(:nope) }.to raise_error(ArgumentError, /unknown displaced rule/)
    end
  end

  describe "best lineup" do
    # Team 1 holds centres 1 and 2 and defence 4; the league starts one D and one flex F that takes a centre.
    let(:lineup_picks) { [Pick.new(1, 1, 1), Pick.new(2, 1, 2), Pick.new(3, 1, 4), Pick.new(4, 2, 3)] }
    let(:lineup_eligibility) { {1 => %w[C F], 2 => %w[C F], 3 => %w[C F], 4 => %w[D], 5 => %w[D], 6 => %w[D]} }
    let(:lineup_bt) do
      described_class.new(picks: lineup_picks, board: board, eligibility: lineup_eligibility, points: points,
        starting_slots: {"D" => 1, "F" => 1}, flex: {"F" => %w[C]})
    end

    it "counts only the players who would start: the position slot, then the flex slot" do
      run = lineup_bt.run(:real)
      expect(lineup_bt.total(run.fetch(1))).to eq(730.0)
      expect(lineup_bt.lineup_total(run.fetch(1))).to eq(450.0) # D 150 + the better centre 300
    end

    it "leaves keepers out" do
      kept = [Pick.new(1, 1, 1, true), Pick.new(2, 1, 2), Pick.new(3, 1, 4), Pick.new(4, 2, 3)]
      bt = described_class.new(picks: kept, board: board, eligibility: lineup_eligibility, points: points,
        starting_slots: {"D" => 1, "F" => 1}, flex: {"F" => %w[C]})
      expect(bt.lineup_total(bt.run(:real).fetch(1))).to eq(430.0) # D 150 + centre 280
    end

    it "gives a two-position player the slot that lets everyone play" do
      e = {1 => %w[C LW], 2 => %w[C], 3 => %w[D]}
      b = [Line.new(1, 50.0, 300.0), Line.new(2, 40.0, 200.0), Line.new(3, 10.0, 100.0)]
      pks = [Pick.new(1, 1, 1), Pick.new(2, 1, 2), Pick.new(3, 1, 3)]
      bt = described_class.new(picks: pks, board: b, eligibility: e, points: {1 => 300, 2 => 200, 3 => 100},
        starting_slots: {"C" => 1, "LW" => 1, "D" => 1}, flex: {})
      expect(bt.lineup_total(bt.run(:real).fetch(1))).to eq(600.0) # LW 300 + C 200 + D 100, not C 300 + nobody for LW
    end

    it "lets a utility slot take a defenseman and leaves out missed time with +healthy+" do
      e = {1 => %w[C UTIL], 2 => %w[D UTIL], 3 => %w[D UTIL]}
      b = [Line.new(1, 50.0, 300.0), Line.new(2, 40.0, 200.0), Line.new(3, 10.0, 150.0)]
      pks = [Pick.new(1, 1, 1), Pick.new(2, 1, 2), Pick.new(3, 1, 3)]
      bt = described_class.new(picks: pks, board: b, eligibility: e, points: {1 => 300, 2 => 200, 3 => 150},
        starting_slots: {"D" => 1, "UTIL" => 1}, flex: {"UTIL" => %w[C D]}, games: {2 => 10}, season_games: 82)
      expect(bt.lineup_total(bt.run(:real).fetch(1))).to eq(500.0) # D 200 + UTIL 300
      expect(bt.lineup_total(bt.run(:real).fetch(1), healthy: true)).to eq(450.0) # player 2 missed time: D 150 + UTIL 300
    end

    it "is part of a league summary on request" do
      summary = lineup_bt.league_summary(%i[real], lineup: true)
      expect(summary[:by_team][:real][1]).to eq(450.0)
    end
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

  describe "drafting shape" do
    # One team picks 1st, 2nd, 3rd and 4th. Player 1 is the best value, a centre; 2 and 3 are defensemen;
    # 4 is a goalie of lower value; 5 a second centre.
    let(:shape_eligibility) { {1 => %w[C F], 2 => %w[D], 3 => %w[D], 4 => %w[G], 5 => %w[C F]} }
    let(:shape_board) do
      [Line.new(1, 50.0, 300.0), Line.new(2, 45.0, 250.0), Line.new(3, 44.0, 190.0), Line.new(4, 20.0, 200.0),
        Line.new(5, 30.0, 220.0)]
    end
    let(:shape_picks) { [Pick.new(1, 1, 1), Pick.new(2, 1, 2), Pick.new(3, 1, 3), Pick.new(4, 1, 4)] }

    def shaped(shape, slots)
      described_class.new(picks: shape_picks, board: shape_board, eligibility: shape_eligibility,
        points: {1 => 1, 2 => 1, 3 => 1, 4 => 1, 5 => 1}, starting_slots: slots, flex: {}, shape: shape)
        .run(:ours).fetch(1).map(&:player_id)
    end

    it "takes the open goalie slot first with +:goalies_first+" do
      expect(shaped([:goalies_first], {"C" => 1, "D" => 2, "G" => 1}).first).to eq(4)
      expect(shaped([], {"C" => 1, "D" => 2, "G" => 1}).first).to eq(1)
    end

    it "passes over a depth defenseman for a forward who projects higher with +:no_depth_defense+" do
      # One D slot, filled by the second pick; the third pick skips the 44-value D (190 points) for the 30-value centre (220 points).
      picks = shaped([:no_depth_defense], {"C" => 1, "D" => 1})
      expect(picks.first(3)).to eq([1, 2, 5])
      expect(shaped([], {"C" => 1, "D" => 1}).first(3)).to eq([1, 2, 3])
    end

    it "still picks when the shape rules out every player left" do
      only_defense = described_class.new(picks: [Pick.new(1, 1, 2), Pick.new(2, 1, 3)],
        board: [Line.new(2, 10.0, 100.0), Line.new(3, 5.0, 90.0)], eligibility: {2 => %w[D], 3 => %w[D]},
        points: {2 => 1, 3 => 1}, starting_slots: {"D" => 1}, flex: {}, shape: [:no_depth_defense])
      expect(only_defense.run(:ours).fetch(1).map(&:player_id)).to eq([2, 3])
    end

    it "rejects an unknown shape" do
      expect { shaped([:nope], {"C" => 1}) }.to raise_error(ArgumentError, /drafting shape/)
    end
  end

  describe "football +:skill_depth+ shape (ADR 0101)" do
    # One team picks six times. Players 1-2 are QBs (the second of higher value than any depth), 3 a kicker,
    # 4-6 RB, WR and TE. One QB, one RB and one K start; "OP" takes a QB too when the league has it.
    let(:eligibility) do
      {1 => %w[QB OP BE], 2 => %w[QB OP BE], 3 => %w[K BE], 4 => %w[RB FLEX BE], 5 => %w[WR FLEX BE], 6 => %w[TE FLEX BE]}
    end
    let(:board) do
      [Line.new(1, 90.0, 300.0), Line.new(2, 80.0, 280.0), Line.new(3, 40.0, 140.0), Line.new(4, 30.0, 200.0),
        Line.new(5, 25.0, 190.0), Line.new(6, 20.0, 150.0)]
    end
    let(:picks) { (1..6).map { Pick.new(it, 1, it) } }

    def football(shape, slots, flex: {})
      described_class.new(picks: picks, board: board, eligibility: eligibility, points: {}, starting_slots: slots,
        flex: flex, shape: shape).run(:ours).fetch(1).map(&:player_id)
    end

    it "benches RB, WR and TE depth, not a second QB or a kicker, once the starters are in" do
      slots = {"QB" => 1, "RB" => 1, "K" => 1}
      expect(football([], slots)).to eq([1, 3, 4, 2, 5, 6]) # the open slots first, then the best value: the bench QB
      expect(football([:skill_depth], slots)).to eq([1, 3, 4, 5, 6, 2])
    end

    it "still takes a QB for an open flex slot that fits him" do
      slots = {"QB" => 1, "OP" => 1, "RB" => 1, "K" => 1}
      expect(football([:skill_depth], slots, flex: {"OP" => %w[QB RB WR TE]}).first(2)).to eq([1, 2])
    end

    it "takes a QB or kicker when no RB, WR or TE is left" do
      only = described_class.new(picks: [Pick.new(1, 1, 1), Pick.new(2, 1, 2)], board: board.first(2),
        eligibility: eligibility, points: {}, starting_slots: {"QB" => 1}, flex: {}, shape: [:skill_depth])
      expect(only.run(:ours).fetch(1).map(&:player_id)).to eq([1, 2])
    end
  end

  describe "tiers ranking" do
    # Two centres of nearly equal value and two defensemen, one far better than the other. Team 1 picks
    # first and fourth, so two picks pass before its turn.
    let(:tier_eligibility) { {1 => %w[C], 2 => %w[C], 3 => %w[D], 4 => %w[D]} }
    let(:tier_board) do
      [Line.new(1, 50.0, 300.0), Line.new(2, 49.0, 299.0), Line.new(3, 40.0, 200.0), Line.new(4, 5.0, 100.0)]
    end
    let(:tier_picks) { [Pick.new(1, 1, 1), Pick.new(2, 2, 2), Pick.new(3, 2, 3), Pick.new(4, 1, 4)] }

    def first_pick(ranking)
      described_class.new(picks: tier_picks, board: tier_board, eligibility: tier_eligibility,
        points: {1 => 1, 2 => 1, 3 => 1, 4 => 1}, starting_slots: {"C" => 1, "D" => 1}, flex: {}, ranking: ranking)
        .run(:ours).fetch(1).first.player_id
    end

    it "takes the best value by default" do
      expect(first_pick(:value)).to eq(1)
    end

    it "takes the best player where waiting costs most with +:tiers+, though his value is lower" do
      expect(first_pick(:tiers)).to eq(3)
    end

    it "ranks what a displaced team takes by waiting cost with +displaced: :tiers+" do
      backtest = described_class.new(picks: [Pick.new(1, 1, 1), Pick.new(2, 2, 1), Pick.new(3, 2, 3), Pick.new(4, 1, 4)],
        board: tier_board, eligibility: tier_eligibility, points: {1 => 1, 2 => 1, 3 => 1, 4 => 1},
        starting_slots: {"C" => 1, "D" => 1}, flex: {}, displaced: :tiers)
      run = backtest.run(1 => :ours, 2 => :real)
      # Team 1's first pick (value ranking would take 1, tiers takes 3), so team 2's real pick of 1 is gone and a
      # displaced team 2 takes by waiting cost: the defenseman (3 or 4), not the centre it was after.
      expect(run.fetch(1).first.player_id).to eq(1)
      expect(run.fetch(2).first.player_id).to eq(2)
    end

    it "changes nothing unless +:tiers+ is chosen" do
      args = {picks: tier_picks, board: tier_board, eligibility: tier_eligibility, points: {1 => 1, 2 => 1, 3 => 1, 4 => 1},
              starting_slots: {"C" => 1, "D" => 1}, flex: {}}
      plain = described_class.new(**args).run(:ours).transform_values { |choices| choices.map(&:player_id) }
      expect(described_class.new(**args, ranking: :value).run(:ours).transform_values { |choices| choices.map(&:player_id) }).to eq(plain)
      expect(described_class.new(**args, displaced: :board).run(1 => :ours, 2 => :real).transform_values { |choices| choices.map(&:player_id) })
        .to eq(described_class.new(**args).run(1 => :ours, 2 => :real).transform_values { |choices| choices.map(&:player_id) })
    end

    it "ranks by value when waiting costs nothing, as when a team picks twice running" do
      backtest = described_class.new(picks: [Pick.new(1, 1, 3), Pick.new(2, 1, 1)], board: tier_board.reverse,
        eligibility: tier_eligibility, points: {1 => 1, 2 => 1, 3 => 1, 4 => 1}, starting_slots: {"C" => 1, "D" => 1},
        flex: {}, ranking: :tiers)
      # No pick passes before its next turn, so every position costs nothing to wait: take the 50-value centre,
      # not the first position in the board's order (a defenseman here).
      expect(backtest.run(:ours).fetch(1).first.player_id).to eq(1)
    end

    it "rejects an unknown ranking" do
      expect { first_pick(:nope) }.to raise_error(ArgumentError, /ranking/)
    end
  end
end
