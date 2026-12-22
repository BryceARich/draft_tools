# frozen_string_literal: true

require_relative "../../lib/draft_tools"

RSpec.describe DraftTools::ValueBoard do
  let(:blended_class) { DraftTools::ProjectionBlend::Blended }
  let(:season_class) { DraftTools::RescoreHistory::Season }

  # An invented two-team hockey league.
  let(:hockey) do
    {game: "fhl", size: 2, roster_slots: {"C" => 1, "LW" => 1, "D" => 1, "G" => 1, "BE" => 1, "IR" => 1}}
  end

  def player(id, points, season: 2026, back: [1])
    blended_class.new(player_id: id, full_name: "P#{id}", season: season, projected_points: points.to_f,
      components: {projection: points.to_f}.merge(back.to_h { [it, points.to_f] }), weights: {}, sources: {})
  end

  def history(id, year, games)
    season_class.new(player_id: id, full_name: "P#{id}", season: year, points: 0.0, by_stat: {}, source: :espn,
      games_played: games)
  end

  # A one-team hockey league with just these slots, so a spec needs only a few players.
  def league(slots)
    {game: "fhl", size: 1, roster_slots: slots}
  end

  def by_id(result)
    result.rows.to_h { [it.player_id, it] }
  end

  # The fill below models who is on a roster once every team has drafted, only to find each
  # position's replacement level. It is not a draft order: the board ranks by value.
  describe "replacement level" do
    it "models full rosters: every starting slot, then the bench with the best remaining players" do
      eligibility = {
        1 => %w[C], 2 => %w[C], 3 => %w[C], 4 => %w[C],
        11 => %w[LW], 12 => %w[LW], 13 => %w[LW],
        21 => %w[D], 22 => %w[D], 23 => %w[D],
        31 => %w[G], 32 => %w[G], 33 => %w[G]
      }
      points = {1 => 100, 2 => 90, 3 => 80, 4 => 70, 11 => 95, 12 => 85, 13 => 60, 21 => 50, 22 => 45, 23 => 40,
                31 => 75, 32 => 65, 33 => 55}
      result = described_class.new(hockey).build(points.map { player(_1, _2) }, eligibility: eligibility)

      # Rostered once the draft is over: C 1,2; LW 11,12; D 21,22; G 31,32 in the starting slots, and
      # the best left, 3 (80) and 4 (70), on the 2 bench spots.
      expect(result.taken).to eq("C" => 4, "LW" => 2, "D" => 2, "G" => 2)
      expect(result.replacement).to eq("C" => 0.0, "LW" => 60.0, "D" => 40.0, "G" => 55.0)
      expect(by_id(result)[11].value).to eq(35.0)
      expect(result.rows.first.player_id).to eq(1)
    end

    it "caps the bench at the league's position limit, else at twice the starting slots" do
      eligibility = {1 => %w[G], 2 => %w[G], 3 => %w[G], 4 => %w[G], 5 => %w[G], 11 => %w[C], 12 => %w[C], 13 => %w[C],
                     41 => %w[C], 42 => %w[C], 43 => %w[C], 44 => %w[C]}
      points = {1 => 100, 2 => 99, 3 => 98, 4 => 97, 5 => 96, 11 => 10, 12 => 9, 13 => 8, 41 => 1, 42 => 1, 43 => 1, 44 => 1}
      settings = hockey.merge(roster_slots: {"C" => 1, "G" => 1, "BE" => 3})
      players = points.map { player(_1, _2) }

      # Six bench spots. With no limits, each position stops at 2 x 1 slot x 2 teams = 4, so two spots
      # stay empty.
      default = described_class.new(settings).build(players, eligibility: eligibility)
      expect(default.taken).to eq("C" => 4, "G" => 4)
      expect(default.replacement["G"]).to eq(96.0)

      limited = described_class.new(settings.merge(position_limits: {"G" => 3})).build(players, eligibility: eligibility)
      expect(limited.taken).to eq("C" => 4, "G" => 5)
      expect(limited.replacement["G"]).to eq(0.0)
    end

    it "measures bench caps against every starter, flex included" do
      settings = {game: "ffl", size: 1, roster_slots: {"TE" => 1, "WR" => 1, "FLEX" => 1, "BE" => 2}}
      eligibility = {1 => %w[TE FLEX], 2 => %w[TE FLEX], 3 => %w[TE FLEX], 4 => %w[TE FLEX], 11 => %w[WR FLEX],
                     12 => %w[WR FLEX], 13 => %w[WR FLEX]}
      points = {1 => 100, 2 => 90, 3 => 80, 4 => 70, 11 => 60, 12 => 50, 13 => 40}
      result = described_class.new(settings).build(points.map { player(_1, _2) }, eligibility: eligibility)
      # TE 1 and 2 start (TE and FLEX), which already reaches TE's cap of 2 x 1 slot, so TEs 3 and 4
      # stay off the bench; WR 12 takes a bench spot and WR's cap leaves the other one empty.
      expect(result.taken).to eq("TE" => 2, "WR" => 2)
      expect(result.replacement).to eq("TE" => 80.0, "WR" => 40.0)
    end

    it "counts a flex starter only toward a position that flex slot takes" do
      settings = {game: "ffl", size: 1, roster_slots: {"WR" => 1, "TE" => 1, "QB" => 1, "WR/TE" => 1}}
      # Player 2 is (oddly) QB-eligible too, and QB is scarcer, but WR/TE can't hold a QB.
      eligibility = {1 => %w[WR], 2 => %w[WR QB WR/TE], 3 => %w[TE], 4 => %w[QB], 5 => %w[WR WR/TE]}
      result = described_class.new(settings).build([player(4, 60), player(1, 50), player(2, 40), player(3, 30),
        player(5, 10)], eligibility: eligibility)
      # 2 starts at WR/TE and counts as a WR, though no QB is left after him.
      expect(result.taken).to eq("WR" => 2, "TE" => 1, "QB" => 1)
    end

    it "fills flex slots and counts the player toward their own position" do
      settings = {game: "fhl", size: 1, roster_slots: {"C" => 1, "LW" => 1, "F" => 1}}
      eligibility = {1 => %w[C F], 2 => %w[C F], 3 => %w[LW F], 4 => %w[C F]}
      result = described_class.new(settings).build([player(1, 50), player(2, 40), player(3, 30), player(4, 20)],
        eligibility: eligibility)
      expect(result.taken).to eq("C" => 2, "LW" => 1)
      expect(result.replacement).to eq("C" => 20.0, "LW" => 0.0)
    end

    it "puts a multi-position player in the scarcer slot" do
      settings = {game: "fhl", size: 1, roster_slots: {"C" => 1, "LW" => 1}}
      eligibility = {1 => %w[C LW], 2 => %w[C], 3 => %w[C], 4 => %w[LW]}
      result = described_class.new(settings).build([player(1, 50), player(2, 40), player(3, 30), player(4, 20)],
        eligibility: eligibility)
      # LW has fewer eligible players left, so 1 takes LW and 2 still starts at C.
      expect(result.replacement).to eq("C" => 30.0, "LW" => 20.0)
    end
  end

  describe "value" do
    it "ranks a kicker below the running backs and receivers who start, though every K slot is filled" do
      settings = {game: "ffl", size: 2, roster_slots: {"RB" => 2, "WR" => 2, "K" => 1, "BE" => 2}}
      rbs = {1 => 200, 2 => 180, 3 => 160, 4 => 150, 5 => 140, 6 => 130, 7 => 100}
      wrs = {11 => 190, 12 => 170, 13 => 150, 14 => 140, 15 => 120, 16 => 110, 17 => 90}
      ks = {31 => 130, 32 => 128, 33 => 100, 34 => 98}
      eligibility = rbs.keys.to_h { [it, %w[RB BE]] }.merge(wrs.keys.to_h { [it, %w[WR BE]] })
        .merge(ks.keys.to_h { [it, %w[K BE]] })
      players = rbs.merge(wrs, ks).map { player(_1, _2) }
      result = described_class.new(settings).build(players, eligibility: eligibility)

      # Kickers are close together, so the best one is only 30 over the 100-point replacement K.
      expect(result.replacement).to eq("RB" => 100.0, "WR" => 90.0, "K" => 100.0)
      rows = by_id(result)
      expect(rows[31].value).to eq(30.0)
      starters = [1, 2, 3, 4, 11, 12, 13, 14]
      expect(starters.map { rows[it].value }.min).to be > rows[31].value
      expect(result.rows.map(&:player_id).index(31)).to be >= starters.size
    end

    it "values a multi-position player at their best position and says which" do
      settings = {game: "fhl", size: 1, roster_slots: {"C" => 1, "LW" => 1, "BE" => 1}}
      eligibility = {1 => %w[C], 2 => %w[LW], 3 => %w[C LW], 4 => %w[C], 5 => %w[LW]}
      result = described_class.new(settings).build(
        [player(1, 100), player(2, 90), player(3, 80), player(4, 70), player(5, 30)], eligibility: eligibility
      )
      # 3 takes the bench spot; C's replacement is 4 (70), LW's is 5 (30).
      row = by_id(result)[3]
      expect(row.position).to eq("LW")
      expect(row.replacement_points).to eq(30.0)
      expect(row.value).to eq(50.0)
    end

    it "leaves out players with no eligibility or no position the league uses" do
      settings = {game: "ffl", size: 1, roster_slots: {"QB" => 1}}
      result = described_class.new(settings).build([player(1, 300), player(2, 100), player(3, 50)],
        eligibility: {1 => %w[QB OP BE], 2 => %w[K BE]})
      expect(result.rows.map(&:player_id)).to eq([1])
      expect(result.unplaced).to eq([2, 3])
    end
  end

  describe "games played" do
    it "flags a skater under the threshold, scaled for short seasons" do
      eligibility = {1 => %w[C], 2 => %w[C]}
      players = [player(1, 90), player(2, 80, season: 2021)]
      history = [history(1, 2024, 82), history(1, 2025, 59), history(2, 2020, 45)]
      rows = by_id(described_class.new(league("C" => 1, "BE" => 1)).build(players, eligibility: eligibility, history: history))

      expect(rows[1].games_played).to eq(2024 => 82, 2025 => 59)
      expect(rows[1].missed_games).to be(true)
      expect(rows[1].flagged_seasons).to eq([2025])
      expect(rows[1].goalie_roles).to be_nil
      # 45 of a 56-game 2020-21 is over the scaled threshold (60 * 56 / 82 = 41). Later seasons aren't shown.
      expect(rows[2].games_played).to eq(2020 => 45)
      expect(rows[2].missed_games).to be(false)
    end

    it "counts a season missed entirely as 0 games, but not the seasons before a rookie's first" do
      eligibility = {1 => %w[C], 2 => %w[C], 3 => %w[C]}
      history = [history(1, 2023, 80), history(1, 2025, 70), history(2, 2025, 75), history(3, 2024, 82)]
      rows = by_id(described_class.new(league("C" => 1, "BE" => 2)).build([player(1, 90), player(2, 80), player(3, 70)],
        eligibility: eligibility, history: history))
      expect(rows[1].games_played).to eq(2023 => 80, 2024 => 0, 2025 => 70)
      expect(rows[1].flagged_seasons).to eq([2024])
      expect(rows[2].games_played).to eq(2025 => 75)
      expect(rows[2].missed_games).to be(false)
      expect(rows[3].games_played).to eq(2024 => 82, 2025 => 0)
    end

    it "treats unknown games as unknown, not missed" do
      rows = by_id(described_class.new(league("C" => 1)).build([player(1, 10)], eligibility: {1 => %w[C]},
        history: [history(1, 2025, nil)]))
      expect(rows[1].games_played).to eq(2025 => nil)
      expect(rows[1].missed_games).to be(false)
    end

    it "scales the points of a player with no line last season, and leaves one who played alone" do
      eligibility = {1 => %w[C F], 2 => %w[C F], 3 => %w[C F]}
      players = (1..3).map { player(it, 100) }
      board = described_class.new(league("F" => 2), availability: {unproven: 0.5, seen_in: :last_season})
      rows = by_id(board.build(players, eligibility: eligibility, seen: Set[1, 2]))
      expect(board.build(players, eligibility: eligibility, seen: Set[1, 2]).unproven).to eq([3])
      expect(rows.values_at(1, 2, 3).map(&:projected_points)).to eq([100.0, 100.0, 50.0]) # 3 has no line
    end

    it "refuses a discount factor outside 0 to 1, and never raises a negative player's points" do
      expect { described_class.new(league("F" => 1), availability: {unproven: 5}) }.to raise_error(ArgumentError, /between 0 and 1/)
      expect { described_class.new(league("F" => 1), availability: {unprovn: 0.5}) }.to raise_error(ArgumentError, /unknown availability/)
      [{unproven: 0.5}, {unproven: 0.5, seen_in: "history"}, {unproven: 0.5, seen_in: :histroy}].each do |option|
        expect { described_class.new(league("F" => 1), availability: option) }.to raise_error(ArgumentError, /seen_in\] must be one of/)
      end
      board = described_class.new(league("F" => 1), availability: {unproven: 0.5, seen_in: :last_season})
      rows = by_id(board.build([player(1, -10), player(2, 10)], eligibility: {1 => %w[C F], 2 => %w[C F]}, seen: Set[9]))
      expect(rows[1].projected_points).to eq(-10.0)
    end

    it "leaves points alone without the option, and when last season could not be read" do
      eligibility = {1 => %w[C F]}
      plain = by_id(described_class.new(league("F" => 1)).build([player(1, 100)], eligibility: eligibility, seen: Set[2]))
      expect(plain[1].projected_points).to eq(100.0)
      blind = described_class.new(league("F" => 1), availability: {unproven: 0.5, seen_in: :last_season})
      expect(by_id(blind.build([player(1, 100)], eligibility: eligibility, seen: Set.new))[1].projected_points).to eq(100.0)
    end

    it "gives goalies a role per season and flags only a drop" do
      eligibility = {1 => %w[G], 2 => %w[G], 3 => %w[G]}
      players = [player(1, 90, back: [1, 2]), player(2, 80, back: [1, 2]), player(3, 70, back: [1, 2])]
      history = [
        history(1, 2024, 60), history(1, 2025, 41), # starter, then shared: dropped
        history(2, 2024, 41), history(2, 2025, 40), # a tandem both years: not flagged
        history(3, 2024, 20), history(3, 2025, 55)  # backup to starter
      ]
      rows = by_id(described_class.new(league("G" => 1, "BE" => 2)).build(players, eligibility: eligibility,
        history: history))
      expect(rows[1].goalie_roles).to eq(2024 => :starter, 2025 => :shared)
      expect(rows[1].flagged_seasons).to eq([2025])
      expect(rows[2].goalie_roles).to eq(2024 => :shared, 2025 => :shared)
      expect(rows[2].missed_games).to be(false)
      expect(rows[3].goalie_roles).to eq(2024 => :backup, 2025 => :starter)
      expect(rows[3].missed_games).to be(false)
    end

    it "doesn't flag a depth player who has never played a full season" do
      history = [history(1, 2023, 40), history(1, 2024, 30), history(1, 2025, 50), history(2, 2023, 30),
        history(2, 2024, 70), history(2, 2025, 20)]
      rows = by_id(described_class.new(league("C" => 1, "BE" => 1)).build([player(1, 50), player(2, 40)],
        eligibility: {1 => %w[C], 2 => %w[C]}, history: history))
      expect(rows[1].missed_games).to be(false)
      # Player 2 became a regular in 2024, so 2025 counts; 2023 came before.
      expect(rows[2].flagged_seasons).to eq([2025])
    end

    describe "goalies read against their teammates" do
      def goalie(id, year, teams, games)
        described_class::GoalieSeason.new(player_id: id, season: year, teams: teams, games_played: games)
      end

      let(:board) { described_class.new(league("G" => 1, "BE" => 2)) }
      let(:eligibility) { {1 => %w[G], 2 => %w[G], 3 => %w[G]} }

      it "calls an injured starter whose games were spread among backups a starter who missed time" do
        history = [history(1, 2024, 62), history(1, 2025, 40)]
        seasons = [goalie(1, 2024, %w[AAA], 62), goalie(1, 2025, %w[AAA], 40), goalie(nil, 2025, %w[AAA], 22),
          goalie(nil, 2025, %w[AAA], 20), goalie(nil, 2025, %w[BBB], 70)]
        rows = by_id(board.build([player(1, 90), player(2, 80), player(3, 70)], eligibility: eligibility,
          history: history, goalie_seasons: seasons))
        expect(rows[1].goalie_roles).to eq(2024 => :starter, 2025 => :starter)
        expect(rows[1].flagged_seasons).to eq([2025])
        expect(rows[1].unconfirmed_role_seasons).to eq([])
      end

      it "keeps a real tandem shared and unflagged, and gives a backup who moved up a positive flag" do
        history = [history(1, 2024, 40), history(1, 2025, 42), history(2, 2024, 20), history(2, 2025, 40)]
        seasons = [goalie(1, 2024, %w[AAA], 40), goalie(1, 2025, %w[AAA], 42), goalie(2, 2024, %w[BBB], 20),
          goalie(2, 2025, %w[BBB], 40), goalie(nil, 2024, %w[AAA], 42), goalie(nil, 2025, %w[AAA], 40),
          goalie(nil, 2024, %w[BBB], 62), goalie(nil, 2025, %w[BBB], 42)]
        rows = by_id(board.build([player(1, 90), player(2, 80), player(3, 70)], eligibility: eligibility,
          history: history, goalie_seasons: seasons))
        expect(rows[1].goalie_roles).to eq(2024 => :shared, 2025 => :shared)
        expect(rows[1].missed_games).to be(false)
        expect(rows[2].goalie_roles).to eq(2024 => :backup, 2025 => :shared)
        expect(rows[2].role_up_seasons).to eq([2025])
        expect(rows[2].missed_games).to be(false)
      end

      it "flags a season missed entirely, and doesn't call the return a promotion" do
        history = [history(1, 2023, 60), history(1, 2025, 58)]
        seasons = [goalie(1, 2023, %w[AAA], 60), goalie(1, 2025, %w[AAA], 58)]
        rows = by_id(board.build([player(1, 90), player(2, 80), player(3, 70)], eligibility: eligibility,
          history: history + [history(2, 2024, 50)], goalie_seasons: seasons))
        expect(rows[1].games_played).to eq(2023 => 60, 2024 => 0, 2025 => 58)
        expect(rows[1].goalie_roles).to eq(2023 => :starter, 2025 => :starter)
        expect(rows[1].flagged_seasons).to eq([2024])
        expect(rows[1].role_up_seasons).to eq([])
      end

      it "needs teammates, and a strict lead, to call a goalie an injured starter" do
        history = [history(1, 2025, 27), history(2, 2025, 27), history(3, 2025, 8)]
        seasons = [goalie(1, 2025, %w[AAA], 27), goalie(2, 2025, %w[AAA], 27), goalie(nil, 2025, %w[AAA], 20),
          goalie(3, 2025, %w[BBB], 8)]
        rows = by_id(board.build([player(1, 90), player(2, 80), player(3, 70)], eligibility: eligibility,
          history: history, goalie_seasons: seasons))
        expect(rows.values_at(1, 2, 3).map { it.goalie_roles[2025] }).to eq(%i[backup backup backup])
        expect(rows.values_at(1, 2, 3).map(&:missed_games)).to eq([false, false, false])
      end

      it "compares a traded goalie with every goalie on his teams" do
        history = [history(1, 2025, 38)]
        seasons = [goalie(1, 2025, %w[AAA BBB], 38), goalie(nil, 2025, %w[BBB], 44), goalie(nil, 2025, %w[CCC], 10)]
        rows = by_id(board.build([player(1, 90), player(2, 80), player(3, 70)], eligibility: eligibility,
          history: history, goalie_seasons: seasons))
        expect(rows[1].goalie_roles).to eq(2025 => :shared)
        expect(rows[1].missed_games).to be(false)
      end

      it "says when a role comes from share alone" do
        rows = by_id(board.build([player(1, 90), player(2, 80), player(3, 70)], eligibility: eligibility,
          history: [history(1, 2025, 40)], goalie_seasons: [goalie(nil, 2025, %w[AAA], 42)]))
        expect(rows[1].goalie_roles).to eq(2025 => :shared)
        expect(rows[1].unconfirmed_role_seasons).to eq([2025])
        expect(rows[2].goalie_roles).to eq({})
      end
    end

    it "builds goalie seasons from NHL rows and the ESPN join" do
      stats = Struct.new(:games_played)
      row = Struct.new(:player_id, :season, :teams, :stats)
      matched = row.new(8_470_000, 2025, %w[AAA], stats.new(55))
      other = row.new(8_480_000, 2025, %w[AAA BBB], stats.new(27))
      seasons = described_class.goalie_seasons([matched, other], {[12, 2025] => matched})
      expect(seasons.map(&:to_h)).to eq([{player_id: 12, season: 2025, teams: %w[AAA], games_played: 55},
        {player_id: nil, season: 2025, teams: %w[AAA BBB], games_played: 27}])
    end

    it "uses football's threshold and season length" do
      settings = {game: "ffl", size: 1, roster_slots: {"QB" => 1}}
      rows = by_id(described_class.new(settings).build([player(1, 300)], eligibility: {1 => %w[QB]},
        history: [history(1, 2019, 16), history(1, 2025, 11), history(1, 2020, 11)]))
      # A regular in 2019; 11 of 17 is under 12, and 11 of 16 is under the scaled 12 * 16 / 17 = 11.3.
      expect(rows[1].flagged_seasons).to eq([2020, 2025])
    end
  end

  it "measures goalies against an 84-game season from 2026-27, and takes an override" do
    eligibility = {1 => %w[G]}
    history = [history(1, 2025, 50), history(1, 2026, 50)]
    rows = by_id(described_class.new(league("G" => 1)).build([player(1, 9, season: 2027)], eligibility: eligibility,
      history: history))
    # 50 of 82 is a starter (61%); 50 of 84 is shared (59.5%).
    expect(rows[1].goalie_roles).to eq(2025 => :starter, 2026 => :shared)
    override = described_class.new(league("G" => 1), season_games: {2026 => 82})
    expect(by_id(override.build([player(1, 9, season: 2027)], eligibility: eligibility, history: history))[1]
      .goalie_roles).to eq(2025 => :starter, 2026 => :starter)
  end

  it "reads eligibility from the season's lines, falling back to earlier seasons" do
    line = Struct.new(:player_id, :eligible_slots)
    this_season = [line.new(1, %w[C F]), line.new(2, nil)]
    last_season = [line.new(1, %w[LW F]), line.new(2, %w[D]), line.new(3, %w[G])]
    expect(described_class.eligibility(this_season, last_season)).to eq(1 => %w[C F], 2 => %w[D], 3 => %w[G])
  end

  it "treats a position limit of 0 as no limit" do
    settings = {game: "fhl", size: 1, roster_slots: {"G" => 1, "BE" => 1}, position_limits: {"G" => 0}}
    result = described_class.new(settings).build([player(1, 9), player(2, 8)], eligibility: {1 => %w[G], 2 => %w[G]})
    expect(result.taken).to eq("G" => 2)
  end

  it "refuses a player list smaller than the league's roster spots, as a truncated pool would be" do
    players = (1..9).map { player(it, 100 - it) }
    eligibility = players.to_h { [it.player_id, %w[C]] }
    expect { described_class.new(hockey).build(players, eligibility: eligibility) }
      .to raise_error(described_class::PoolTooSmall, /9 players for 10 roster spots/)
  end

  it "names positions with nobody left" do
    eligibility = {1 => %w[C], 2 => %w[C], 3 => %w[C], 4 => %w[LW], 5 => %w[LW], 6 => %w[D], 7 => %w[D], 8 => %w[G],
                   9 => %w[G], 10 => %w[G], 11 => %w[D]}
    result = described_class.new(hockey).build(eligibility.keys.map { player(it, 50 - it) }, eligibility: eligibility)
    # The two bench spots go to 3 (C) and 10 (G), the best left.
    expect(result.exhausted).to eq(%w[C LW G])
  end

  it "rejects a league it can't value" do
    expect { described_class.new(hockey.merge(game: "fba")) }.to raise_error(ArgumentError, /unknown game/)
    expect { described_class.new(hockey.merge(size: 0)) }.to raise_error(ArgumentError, /team/)
    expect { described_class.new(hockey.merge(roster_slots: {"BE" => 3})) }.to raise_error(ArgumentError, /starting/)
  end

  describe "#goalie_report" do
    it "reads one goalie's roles by season, the way #build does" do
      report = described_class.new(hockey).goalie_report(7, {2025 => 60, 2024 => 15})
      expect(report.values_at(:goalie_roles, :flagged_seasons, :role_up_seasons))
        .to eq([{2024 => :backup, 2025 => :starter}, [], [2025]])
    end

    it "flags a season missed entirely" do
      report = described_class.new(hockey).goalie_report(7, {2024 => 62, 2025 => 0})
      expect(report[:flagged_seasons]).to eq([2025])
    end
  end
end

RSpec.describe DraftTools::ValueBoard, "inputs" do
  def blended(components)
    DraftTools::ProjectionBlend::Blended.new(player_id: 1, full_name: "P1", season: 2025, projected_points: 100.0,
      components: components, weights: {}, sources: {})
  end

  it "shows the seasons and projection a board used" do
    settings = {game: "fhl", size: 1, roster_slots: {"C" => 1}}
    result = described_class.new(settings).build([blended(projection: 100.0, 1 => 90.0, 3 => 80.0)],
      eligibility: {1 => %w[C]})
    expect(result.inputs.to_h).to eq(season: 2025, history_seasons: [2022, 2024], projection: true)
  end

  it "says when no projection was used" do
    expect(described_class.inputs([blended(1 => 90.0)]).projection).to be(false)
  end
end

RSpec.describe DraftTools::ValueBoard, "a combined forward slot" do
  def blended(id, points)
    DraftTools::ProjectionBlend::Blended.new(player_id: id, full_name: "P#{id}", season: 2025, projected_points: points,
      components: {projection: points}, weights: {}, sources: {})
  end

  # An invented league that starts "F" forwards and D, as ESPN leagues may, not C, LW and RW.
  let(:settings) { {game: "fhl", size: 1, roster_slots: {"F" => 1, "D" => 1, "UTIL" => 1}} }
  let(:board) { described_class.new(settings) }

  it "treats F as a position, so forwards are valued and not left unplaced" do
    expect(board.positions).to contain_exactly("F", "D")
    expect(board.flex_slots["UTIL"]).to include("F", "D")
    players = [blended(1, 300.0), blended(2, 200.0), blended(3, 150.0), blended(4, 100.0)]
    eligibility = {1 => %w[F UTIL], 2 => %w[F UTIL], 3 => %w[D UTIL], 4 => %w[D UTIL]}
    result = board.build(players, eligibility: eligibility)
    expect(result.unplaced).to be_empty
    expect(result.rows.first.position).to eq("F")
    expect(result.replacement.keys).to contain_exactly("F", "D")
  end
end

RSpec.describe DraftTools::ValueBoard, "calibration" do
  def blended(id, points)
    DraftTools::ProjectionBlend::Blended.new(player_id: id, full_name: "P#{id}", season: 2025, projected_points: points,
      components: {projection: points}, weights: {}, sources: {})
  end

  let(:settings) { {game: "fhl", size: 1, roster_slots: {"C" => 1, "G" => 1}} }
  let(:eligibility) { {1 => %w[C], 2 => %w[C], 3 => %w[G], 4 => %w[G]} }
  let(:players) { [blended(1, 300.0), blended(2, 200.0), blended(3, 300.0), blended(4, 200.0)] }

  it "puts each position's blended points through its own line, keeping the raw number" do
    board = described_class.new(settings, calibration: {"F" => [0.0, 1.0], "G" => [0.0, 0.5]})
    rows = board.build(players, eligibility: eligibility).rows.to_h { [it.player_id, it] }
    expect(rows[1].projected_points).to eq(300.0)
    expect(rows[3].projected_points).to eq(150.0)
    expect(rows[3].raw_points).to eq(300.0)
  end

  it "ranks a goalie below a forward with the same blend once goalies are shrunk" do
    board = described_class.new(settings, calibration: described_class::CALIBRATION)
    rows = board.build(players, eligibility: eligibility).rows
    expect(rows.find { it.player_id == 1 }.projected_points).to be > rows.find { it.player_id == 3 }.projected_points
  end

  it "changes nothing without a calibration" do
    row = described_class.new(settings).build(players, eligibility: eligibility).rows.first
    expect(row.raw_points).to be_nil
    expect(row.projected_points).to eq(300.0)
  end
end
