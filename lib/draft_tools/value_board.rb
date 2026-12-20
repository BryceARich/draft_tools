# frozen_string_literal: true

module DraftTools
  # Value over replacement for a points league: each player's projected points minus a
  # replacement-level player's at their best eligible position, from the league's roster slots and
  # team count, bench included (ADR 0005 in +docs/adr/0005-value-over-replacement.md+).
  #
  # Games played is shown, never used to adjust a number. Skaters and football players are flagged
  # when a weighted history season falls under a games threshold; goalies get a role per season
  # (starter, shared, backup) and are flagged only when it drops.
  #
  # Everything is computed in memory from the settings and players given, so nothing league-specific
  # is written anywhere.
  #
  # @example A hockey board
  #   settings = SportsIngest::ESPN::Read::LeagueSettings.new(game: :hockey).fetch(league_id, season: 2027)
  #   board = DraftTools::ValueBoard.new(settings)
  #   result = board.build(blended, eligibility: {3_114_727 => %w[C LW F UTIL BE IR]}, history: seasons)
  #   result.rows.first.value         # => 84.2
  #   result.replacement["D"]         # => 141.0
  class ValueBoard
    # Slots that take players from more than one position, by game. Every other starting slot is a
    # position, so an unknown +"slot_<id>"+ counts as one.
    FLEX_SLOTS = {
      hockey: %w[F UTIL].freeze,
      football: %w[RB/WR WR/TE FLEX OP DL DB DP].freeze
    }.freeze

    # Slots that aren't starting slots.
    BENCH = "BE"
    # Injured reserve: not counted toward replacement.
    INJURED_RESERVE = "IR"

    # Games-played thresholds under which a season is flagged, for a full-length season. Placeholders.
    MISSED_GAMES = {hockey: 60, football: 12}.freeze

    # Goalie roles by share of the season's games: at least +:starter+ is a starter, at least
    # +:shared+ is a 1A/1B, anything lower a backup. Placeholders.
    GOALIE_ROLES = {starter: 0.60, shared: 0.35}.freeze

    # Bench cap per team for a position the league sets no limit on: this many times its starting slots.
    DEFAULT_CAP_MULTIPLE = 2

    # Goalie roles, worst to best.
    ROLE_RANKS = {backup: 0, shared: 1, starter: 2}.freeze

    # One player on the board.
    #
    # @!attribute [r] player_id
    #   @return [Integer] ESPN's player ID
    # @!attribute [r] full_name
    #   @return [String]
    # @!attribute [r] projected_points
    #   @return [Float] from {ProjectionBlend::Blended#projected_points}
    # @!attribute [r] position
    #   @return [String] the eligible position the value is measured at (the best one)
    # @!attribute [r] replacement_points
    #   @return [Float] the replacement level at +position+
    # @!attribute [r] value
    #   @return [Float] +projected_points - replacement_points+
    # @!attribute [r] games_played
    #   @return [Hash{Integer => Integer, nil}] start year => games played, for each weighted history
    #     season the player has; +nil+ when unknown
    # @!attribute [r] goalie_roles
    #   @return [Hash{Integer => Symbol}, nil] start year => +:starter+, +:shared+ or +:backup+; +nil+
    #     for anyone but a hockey goalie
    # @!attribute [r] missed_games
    #   @return [Boolean] true if a season was under the games threshold, or a goalie's role dropped
    # @!attribute [r] flagged_seasons
    #   @return [Array<Integer>] the start years that set the flag
    Row = Struct.new(:player_id, :full_name, :projected_points, :position, :replacement_points, :value,
      :games_played, :goalie_roles, :missed_games, :flagged_seasons, keyword_init: true)

    # A built board.
    #
    # @!attribute [r] rows
    #   @return [Array<Row>] best value first
    # @!attribute [r] replacement
    #   @return [Hash{String => Float}] position => replacement level (+0.0+ when nobody is left)
    # @!attribute [r] taken
    #   @return [Hash{String => Integer}] position => players rostered league-wide, starters and bench
    # @!attribute [r] unplaced
    #   @return [Array<Integer>] player IDs left off: no eligibility given, or no position this league uses
    Result = Struct.new(:rows, :replacement, :taken, :unplaced, keyword_init: true)

    # @return [Symbol] +:hockey+ or +:football+
    attr_reader :game

    # @return [Integer] number of teams
    attr_reader :teams

    # @return [Hash{String => Integer}] starting slot => count per team (no bench or IR)
    attr_reader :starting_slots

    # @return [Integer] bench spots per team
    attr_reader :bench

    # @return [Hash{String => Integer}] position => most players per roster the league allows
    attr_reader :position_limits

    # @param settings [Hash] a +LeagueSettings#fetch+ Hash: +:game+ (+"fhl"+ / +"ffl"+), +:size+,
    #   +:roster_slots+ and, optionally, +:position_limits+ (position => most per roster)
    # @param missed_games [Integer, nil] games threshold for a full-length season; {MISSED_GAMES} by default
    # @param goalie_roles [Hash{Symbol => Float}] shares as {GOALIE_ROLES}
    # @param cap_multiple [Numeric] see {DEFAULT_CAP_MULTIPLE}
    # @raise [ArgumentError] for an unknown game, no teams, or no starting slots
    def initialize(settings, missed_games: nil, goalie_roles: GOALIE_ROLES, cap_multiple: DEFAULT_CAP_MULTIPLE)
      @game = game_of(settings[:game])
      @teams = Integer(settings.fetch(:size))
      raise ArgumentError, "a league needs at least one team" unless teams.positive?

      slots = settings.fetch(:roster_slots)
      @bench = slots.fetch(BENCH, 0)
      @starting_slots = slots.except(BENCH, INJURED_RESERVE).select { |_, count| count.positive? }.freeze
      raise ArgumentError, "the league has no starting slots" if starting_slots.empty?

      @position_limits = (settings[:position_limits] || {}).freeze
      @missed_games = missed_games || MISSED_GAMES.fetch(game)
      @goalie_roles = goalie_roles
      @cap_multiple = cap_multiple
    end

    # Positions: starting slots that hold one kind of player.
    #
    # @return [Array<String>]
    def positions
      starting_slots.keys - FLEX_SLOTS.fetch(game)
    end

    # Games each team plays in a season, by start year. Shortened NHL seasons and the NFL's move to
    # 17 games are known; anything else is a full season.
    #
    # @param season [Integer] start year
    # @return [Integer]
    def season_games(season)
      if game == :hockey
        {2012 => 48, 2019 => 70, 2020 => 56}.fetch(season, 82)
      else
        (season >= 2021) ? 17 : 16
      end
    end

    # Builds the board.
    #
    # @param blended [Array<ProjectionBlend::Blended>] the players to value
    # @param eligibility [Hash{Integer => Array<String>}] ESPN player ID => slot names the player was
    #   eligible for that season (ESPN's +eligibleSlots+), such as +["C", "LW", "F", "UTIL", "BE", "IR"]+
    # @param history [Array<RescoreHistory::Season>] rescored past seasons, for games played; seasons
    #   a player's blend doesn't weight are ignored
    # @return [Result]
    def build(blended, eligibility:, history: [])
      placed, unplaced = blended.partition { |b| eligible_positions(eligibility[b.player_id]).any? }
      players = placed.sort_by { -it.projected_points }
      roster = fill(players, eligibility)
      replacement = replacement_levels(players, eligibility, roster)
      seasons = history.group_by(&:player_id)
      rows = players.map { |b| row(b, eligibility[b.player_id], replacement, seasons.fetch(b.player_id, [])) }
      Result.new(rows: rows.sort_by { -it.value }, replacement: replacement,
        taken: roster.values.tally.then { |t| positions.to_h { [it, t.fetch(it, 0)] } },
        unplaced: unplaced.map(&:player_id))
    end

    private

    def game_of(value)
      case value.to_s
      when "fhl", "hockey" then :hockey
      when "ffl", "football" then :football
      else raise ArgumentError, "unknown game #{value.inspect}"
      end
    end

    def eligible_positions(slots)
      positions & Array(slots)
    end

    # Starters league-wide, then the bench. Returns player ID => the position they count toward.
    def fill(players, eligibility)
      open = starting_slots.transform_values { it * teams }
      remaining = positions.to_h { |pos| [pos, players.count { eligibility[it.player_id].include?(pos) }] }
      roster = {}
      bench_left = bench * teams
      players.each do |player|
        slots = eligibility[player.player_id]
        home = eligible_positions(slots)
        home.each { remaining[it] -= 1 }
        totals = roster.values.tally
        position = starter_slot(home, slots, open, remaining, totals)
        if position
          roster[player.player_id] = position
        elsif bench_left.positive? && (position = bench_position(home, remaining, totals))
          roster[player.player_id] = position
          bench_left -= 1
        end
      end
      roster
    end

    # An open position slot (the scarcest), else an open flex slot. Returns the position counted.
    def starter_slot(home, slots, open, remaining, totals)
      if (pos = scarcest(home.select { open[it].positive? }, remaining))
        open[pos] -= 1
        return pos
      end
      room = home.reject { limited?(it, totals) }
      flex = (FLEX_SLOTS.fetch(game) & slots).select { open.fetch(it, 0).positive? }
      return nil if flex.empty? || room.empty?

      open[flex.first] -= 1
      scarcest(room, remaining)
    end

    def bench_position(home, remaining, totals)
      scarcest(home.select { totals.fetch(it, 0) < bench_cap(it) }, remaining)
    end

    def scarcest(candidates, remaining)
      candidates.min_by { remaining.fetch(it) }
    end

    def limited?(position, totals)
      limit = position_limits[position]
      limit&.positive? && totals.fetch(position, 0) >= limit * teams
    end

    def bench_cap(position)
      limit = position_limits[position]
      per_team = (limit&.positive?) ? limit : starting_slots.fetch(position) * @cap_multiple
      per_team * teams
    end

    def replacement_levels(players, eligibility, roster)
      positions.to_h do |pos|
        best = players.find { !roster.key?(it.player_id) && eligibility[it.player_id].include?(pos) }
        [pos, best ? best.projected_points.to_f : 0.0]
      end
    end

    def row(blended, slots, replacement, seasons)
      pos = eligible_positions(slots).max_by { blended.projected_points - replacement.fetch(it) }
      weighted = blended.components.keys.grep(Integer).map { blended.season - it }
      by_year = seasons.select { weighted.include?(it.season) }.to_h { [it.season, it.games_played] }.sort.to_h
      goalie = game == :hockey && Array(slots).include?("G")
      roles = goalie ? by_year.filter_map { |year, gp| [year, role(gp, year)] if gp }.to_h : nil
      flagged = goalie ? dropped(roles) : short(by_year)
      Row.new(player_id: blended.player_id, full_name: blended.full_name,
        projected_points: blended.projected_points, position: pos, replacement_points: replacement.fetch(pos),
        value: blended.projected_points - replacement.fetch(pos), games_played: by_year,
        goalie_roles: roles, missed_games: flagged.any?, flagged_seasons: flagged)
    end

    def role(games, season)
      share = games.to_f / season_games(season)
      if share >= @goalie_roles.fetch(:starter) then :starter
      elsif share >= @goalie_roles.fetch(:shared) then :shared
      else :backup
      end
    end

    def dropped(roles)
      roles.each_cons(2).filter_map do |(year_before, before), (year, now)|
        year if year == year_before + 1 && ROLE_RANKS.fetch(now) < ROLE_RANKS.fetch(before)
      end
    end

    # Seasons under the threshold, scaled to the season's length.
    def short(by_year)
      full = (game == :hockey) ? 82 : 17
      by_year.filter_map do |year, games|
        year if games && games < (@missed_games * season_games(year).to_f / full)
      end
    end
  end
end
