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
    # Slots that take players from more than one position, by game, with the positions each takes.
    # Every other starting slot is a position, so an unknown +"slot_<id>"+ counts as one.
    FLEX_SLOTS = {
      hockey: {"F" => %w[C LW RW], "UTIL" => %w[C LW RW D]}.freeze,
      football: {
        "RB/WR" => %w[RB WR], "WR/TE" => %w[WR TE], "FLEX" => %w[RB WR TE], "OP" => %w[QB RB WR TE],
        "DL" => %w[DT DE], "DB" => %w[CB S], "DP" => %w[DT DE LB CB S]
      }.freeze
    }.freeze

    # Slots that aren't starting slots.
    BENCH = "BE"
    # Injured reserve: not counted toward replacement.
    INJURED_RESERVE = "IR"

    # Games-played thresholds under which a season is flagged, for a season of
    # {SeasonGames::REFERENCE} games; scaled to each season's length. Placeholders.
    MISSED_GAMES = {hockey: 60, football: 12}.freeze

    # Goalie roles by share of the season's games: at least +:starter+ is a starter, at least
    # +:shared+ is a 1A/1B, anything lower a backup. Placeholders.
    GOALIE_ROLES = {starter: 0.60, shared: 0.35}.freeze

    # Per-position calibration of blended points, +[intercept, slope]+ so that
    # +calibrated = intercept + slope * blended+ (ADR 0045 in +docs/adr/0045-shrink-predictions-per-position.md+).
    # Fitted on two leagues' hockey seasons 2023-24 to 2025-26, the top 300 forwards, 150 defensemen and
    # 60 goalies a season, and checked on a season held out. Slopes under 1 are regression to the mean
    # plus the expected cost of missed time. Placeholders to re-fit as more seasons come in.
    CALIBRATION = {"F" => [-1.2, 0.93], "D" => [5.1, 0.86], "G" => [33.8, 0.70]}.freeze

    # The slots whose players calibrate as forwards.
    FORWARD_SLOTS = %w[C LW RW F].freeze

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
    #   @return [Hash{Integer => Integer, nil}] start year => games played, for each history season
    #     before the one projected; +0+ for a season missed entirely after the player's first, +nil+
    #     when unknown. Seasons before the player's first line are left out
    # @!attribute [r] goalie_roles
    #   @return [Hash{Integer => Symbol}, nil] start year => +:starter+, +:shared+ or +:backup+; +nil+
    #     for anyone but a hockey goalie
    # @!attribute [r] missed_games
    #   @return [Boolean] true if a regular's season was under the games threshold, or a goalie
    #     missed time as his team's starter or dropped a role
    # @!attribute [r] flagged_seasons
    #   @return [Array<Integer>] the start years that set the flag
    # @!attribute [r] role_up_seasons
    #   @return [Array<Integer>, nil] start years a goalie's role rose from the season before (good
    #     news, shown apart from the flag); +nil+ for anyone but a hockey goalie
    # @!attribute [r] unconfirmed_role_seasons
    #   @return [Array<Integer>, nil] start years a goalie's role came from his share alone, with no
    #     NHL teammates to compare (no NHL match); +nil+ for anyone but a hockey goalie
    # @!attribute [r] raw_points
    #   @return [Float, nil] the blended points before calibration (ADR 0045); +projected_points+ is the
    #     calibrated number when the board was built with a +calibration+, and +raw_points+ is +nil+ without one
    # @!attribute [r] games_override
    #   @return [Hash{Integer => GamesOverrides::Override}, nil] season => the maintainer's "full",
    #     "partial (N games)" or "none" for it, already applied to +projected_points+ (ADR 0041); +nil+ if none
    Row = Struct.new(:player_id, :full_name, :projected_points, :position, :replacement_points, :value,
      :games_played, :goalie_roles, :missed_games, :flagged_seasons, :role_up_seasons, :unconfirmed_role_seasons,
      :games_override, :raw_points, keyword_init: true)

    # One NHL goalie's season, for reading goalie roles against teammates.
    #
    # @!attribute [r] player_id
    #   @return [Integer, nil] ESPN's player ID, or +nil+ for a goalie ESPN's pool didn't match
    # @!attribute [r] season
    #   @return [Integer] start year
    # @!attribute [r] teams
    #   @return [Array<String>] every team the goalie played for that season (more than one if traded)
    # @!attribute [r] games_played
    #   @return [Integer]
    GoalieSeason = Struct.new(:player_id, :season, :teams, :games_played, keyword_init: true)

    # The keys {#initialize}'s +availability:+ takes.
    AVAILABILITY_KEYS = %i[unproven seen_in].freeze
    # The seasons +availability:+'s +:seen_in+ may look at.
    AVAILABILITY_SEEN_IN = %i[last_season history].freeze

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
    # @!attribute [r] exhausted
    #   @return [Array<String>] positions with nobody left after the rosters fill, so their replacement
    #     level is +0.0+ and their values are too high. With a full player pool this stays empty; if
    #     it isn't, check the pool first
    # @!attribute [r] inputs
    #   @return [Inputs] the seasons and projection the blended numbers came from
    # @!attribute [r] unproven
    #   @return [Array<Integer>] IDs of players whose points the +availability:+ option cut, empty without it
    Result = Struct.new(:rows, :replacement, :taken, :unplaced, :exhausted, :inputs, :unproven, keyword_init: true)

    # What a board was built from, for showing beside it.
    #
    # @!attribute [r] season
    #   @return [Integer, nil] the season valued (start year)
    # @!attribute [r] history_seasons
    #   @return [Array<Integer>] start years of the past seasons that fed at least one player, oldest first
    # @!attribute [r] projection
    #   @return [Boolean] whether ESPN's projection for +season+ fed at least one player (its preseason
    #     row, ADR 0019)
    Inputs = Struct.new(:season, :history_seasons, :projection, keyword_init: true)

    # The inputs a set of blended players came from.
    #
    # @param blended [Array<ProjectionBlend::Blended>]
    # @return [Inputs]
    def self.inputs(blended)
      keys = blended.flat_map { it.components.keys }.uniq
      season = blended.first&.season
      Inputs.new(season: season, history_seasons: season ? keys.grep(Integer).map { season - it }.sort : [],
        projection: keys.include?(:projection))
    end

    # Raised when there are fewer players than roster spots, which means the player pool is
    # incomplete (ESPN returns 50 players to a request with no filter).
    class PoolTooSmall < ArgumentError; end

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
    # @param season_games [Hash{Integer => Integer}] start year => games per team, overriding {SeasonGames}
    # @param calibration [Hash{String => Array(Float, Float)}, nil] +"F"+, +"D"+ and +"G"+ =>
    #   +[intercept, slope]+ applied to blended points before values are computed; {CALIBRATION} for the
    #   fitted defaults, +nil+ (the default here) for none
    # @param availability [Hash{Symbol => Numeric}, nil] what to do with a player the board cannot expect to play,
    #   known at draft time from the season before (ADR 0074): +:unproven+ multiplies the points of a player
    #   who has not played in the seasons it looks at, as +{unproven: 0.5, seen_in: :history}+ (a number from 0 to 1;
    #   +:seen_in+ is required: +:history+ cuts only a player with no game in the three seasons before, +:last_season+
    #   also one who missed just last year, which ADR 0041 argues against; {Web::ReviewSource} decides who counts as seen);
    #   applied after calibration, to positive points only; +nil+ (the default here) for none. It does
    #   nothing when +build+ is given no +seen+ (a season ESPN doesn't keep).
    # @raise [ArgumentError] for an unknown game, no teams, or no starting slots
    def initialize(settings, missed_games: nil, goalie_roles: GOALIE_ROLES, cap_multiple: DEFAULT_CAP_MULTIPLE,
      season_games: {}, calibration: nil, availability: nil)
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
      @season_games = season_games
      @calibration = calibration
      @availability = availability
      if availability
        unknown = availability.keys - AVAILABILITY_KEYS
        raise ArgumentError, "unknown availability option #{unknown.first.inspect}" if unknown.any?
        raise ArgumentError, "availability[:unproven] must be between 0 and 1" unless (0..1).cover?(availability.fetch(:unproven, 1))
        unless AVAILABILITY_SEEN_IN.include?(availability[:seen_in])
          raise ArgumentError, "availability[:seen_in] must be one of #{AVAILABILITY_SEEN_IN.join(", ")}, so the choice is explicit " \
            "(:last_season also cuts a veteran who missed a year; ADR 0041, ADR 0074); got #{availability[:seen_in].inspect}"
        end
      end
    end

    # Positions: starting slots that hold one kind of player.
    #
    # @return [Array<String>]
    def positions
      starting_slots.keys - flex_slots.keys
    end

    # The flex slots this league really has. ESPN hockey leagues may start a combined +"F"+ slot
    # instead of +"C"+, +"LW"+ and +"RW"+: with none of those in the league, +"F"+ is a position of
    # its own (forwards are eligible for it), and a +"UTIL"+ slot takes it too.
    #
    # @return [Hash{String => Array<String>}] flex slot => the positions it takes
    def flex_slots
      @flex_slots ||= begin
        table = FLEX_SLOTS.fetch(game)
        combined = table.select { |slot, takes| starting_slots.key?(slot) && (takes & starting_slots.keys).empty? }
        table.except(*combined.keys).transform_values do |takes|
          takes + combined.select { |_, own| (own - takes).empty? }.keys
        end
      end
    end

    # Games each team plays in a season: the +season_games+ given, else {SeasonGames}.
    #
    # @param season [Integer] start year
    # @return [Integer]
    def season_games(season)
      @season_games.fetch(season) { SeasonGames.for(game, season) }
    end

    # Each player's eligible slots from the player pool's lines (+sports_ingest+
    # +PlayerStats#eligible_slots+), ready for {#build}. Give the season being valued first, then
    # earlier seasons as a fallback: a player with no line that season (no projection, or not played
    # yet) takes the most recent eligibility found. The first set that has a player wins.
    #
    # @param line_sets [Array<Array<#player_id, #eligible_slots>>] lines, best source first
    # @return [Hash{Integer => Array<String>}] ESPN player ID => slot names
    # @example The season's projections, then last season's actuals
    #   eligibility = DraftTools::ValueBoard.eligibility(pool.projected_stats(seasons: [2026]),
    #     pool.actual_stats(seasons: [2025]))
    def self.eligibility(*line_sets)
      line_sets.each_with_object({}) do |lines, slots|
        lines.each { |line| slots[line.player_id] ||= Array(line.eligible_slots) if Array(line.eligible_slots).any? }
      end
    end

    # Every NHL goalie's seasons, for {#build}'s +goalie_seasons+.
    #
    # @param rows [Array<SportsIngest::NHL::SeasonTotal>] +SeasonStats#goalies(seasons: ...)+, every goalie
    # @param nhl_index [Hash{Array(Integer, Integer) => SportsIngest::NHL::SeasonTotal}] from
    #   {RescoreHistory#nhl_index}, to put ESPN IDs on the goalies it matched
    # @return [Array<GoalieSeason>]
    # @example
    #   rows = nhl.goalies(seasons: [2023, 2024, 2025])
    #   seasons = DraftTools::ValueBoard.goalie_seasons(rows, history_tool.nhl_index(lines, nhl, player_map))
    def self.goalie_seasons(rows, nhl_index)
      espn = nhl_index.to_h { |(espn_id, season), row| [[row.player_id.to_s, season], espn_id] }
      rows.map do |row|
        GoalieSeason.new(player_id: espn[[row.player_id.to_s, row.season]], season: row.season, teams: row.teams,
          games_played: row.stats.games_played.to_i)
      end
    end

    # Builds the board.
    #
    # @param blended [Array<ProjectionBlend::Blended>] the players to value
    # @param eligibility [Hash{Integer => Array<String>}] ESPN player ID => slot names the player was
    #   eligible for that season (ESPN's +eligibleSlots+), such as +["C", "LW", "F", "UTIL", "BE", "IR"]+
    # @param history [Array<RescoreHistory::Season>] the rescored past seasons the blend used (as
    #   {ProjectionBlend#from_pool} fetches them), for games played; the seasons it covers are the ones
    #   shown
    # @param goalie_seasons [Array<GoalieSeason>] every NHL goalie's seasons ({.goalie_seasons}), so a
    #   goalie's role is read against his teammates; without them roles come from share alone
    # @param seen [#include?, nil] IDs of players who played in the seasons the +availability:+ option looks
    #   at; a player not in it is cut. +nil+ or empty (a season ESPN doesn't keep) cuts nobody
    # @return [Result]
    # @raise [PoolTooSmall] if fewer players can be placed than the league has roster spots
    def build(blended, eligibility:, history: [], goalie_seasons: [], seen: nil)
      raw = blended.to_h { [it.player_id, it.projected_points] }
      blended = calibrate(blended, eligibility)
      before = blended
      blended = discount_unavailable(blended, seen) if @availability && seen&.any?
      cut = before.zip(blended).filter_map { |a, b| a.player_id unless a.equal?(b) }
      placed, unplaced = blended.partition { |b| eligible_positions(eligibility[b.player_id]).any? }
      spots = teams * (starting_slots.values.sum + bench)
      if placed.size < spots
        raise PoolTooSmall, "#{placed.size} players for #{spots} roster spots; is the player pool complete?"
      end

      players = placed.sort_by { -it.projected_points }
      roster = fill(players, eligibility)
      replacement = replacement_levels(players, eligibility, roster)
      seasons = history.group_by(&:player_id)
      years = history.map(&:season).uniq.sort
      @goalie_index = goalie_seasons.group_by(&:season)
      rows = players.map do |b|
        row(b, eligibility[b.player_id], replacement, games_by_year(b, seasons.fetch(b.player_id, []), years))
      end
      rows.each { it.raw_points = raw.fetch(it.player_id) } if @calibration
      Result.new(rows: rows.sort_by { -it.value }, replacement: replacement,
        taken: roster.values.tally.then { |t| positions.to_h { [it, t.fetch(it, 0)] } },
        unplaced: unplaced.map(&:player_id),
        exhausted: positions.reject { |pos| players.any? { !roster.key?(it.player_id) && eligibility[it.player_id].include?(pos) } },
        inputs: self.class.inputs(blended), unproven: cut)
    end

    # One goalie's roles and flags by season, read the way {#build} reads them, for pages that look
    # back at a season rather than build a board (the draft review, C2-11).
    #
    # @param player_id [Integer] ESPN's player ID
    # @param games_by_year [Hash{Integer => Integer}] start year => games played, oldest first
    # @param goalie_seasons [Array<GoalieSeason>] every NHL goalie's seasons ({.goalie_seasons}); without
    #   them roles come from share alone
    # @return [Hash{Symbol => Object}] +:goalie_roles+ (start year => role), +:flagged_seasons+,
    #   +:role_up_seasons+ and +:unconfirmed_role_seasons+, as on {Row}
    # @example
    #   board.goalie_report(123, {2024 => 30, 2025 => 60})[:role_up_seasons] # => [2025]
    def goalie_report(player_id, games_by_year, goalie_seasons: [])
      @goalie_index = goalie_seasons.group_by(&:season)
      goalie_fields(player_id, games_by_year.sort.to_h)
    end

    private

    # Blended players with each one's points calibrated for his position group (a player eligible for
    # more than one group takes the highest), or +blended+ untouched with no calibration.
    def calibrate(blended, eligibility)
      return blended unless @calibration

      blended.map do |player|
        groups = position_groups(eligibility[player.player_id])
        scaled = groups.filter_map do |group|
          intercept, slope = @calibration[group]
          intercept + slope * player.projected_points if intercept
        end
        scaled.empty? ? player : player.dup.tap { it.projected_points = scaled.max }
      end
    end

    # Points of a player not in +seen+, scaled by the +:unproven+ factor; everyone else untouched.
    def discount_unavailable(blended, seen)
      factor = @availability[:unproven]
      return blended unless factor

      blended.map do |player|
        next player if seen.include?(player.player_id) || !player.projected_points.positive?

        player.dup.tap { it.projected_points = player.projected_points * factor }
      end
    end

    # "F", "D" and "G" for the slots a player is eligible for.
    def position_groups(slots)
      slots = Array(slots)
      [("F" if slots.intersect?(FORWARD_SLOTS)), ("D" if slots.include?("D")), ("G" if slots.include?("G"))].compact
    end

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

    # Starters league-wide, then the bench in a second pass, so the bench caps count every starter.
    # Returns player ID => the position they count toward.
    def fill(players, eligibility)
      roster = {}
      open = starting_slots.transform_values { it * teams }
      remaining = remaining_counts(players, eligibility)
      players.each do |player|
        slots = eligibility[player.player_id]
        home = eligible_positions(slots)
        home.each { remaining[it] -= 1 }
        position = starter_slot(home, slots, open, remaining, roster.values.tally)
        roster[player.player_id] = position if position
      end

      bench_left = bench * teams
      left = players.reject { roster.key?(it.player_id) }
      remaining = remaining_counts(left, eligibility)
      left.each do |player|
        break unless bench_left.positive?

        home = eligible_positions(eligibility[player.player_id])
        home.each { remaining[it] -= 1 }
        next unless (position = bench_position(home, remaining, roster.values.tally))

        roster[player.player_id] = position
        bench_left -= 1
      end
      roster
    end

    def remaining_counts(players, eligibility)
      positions.to_h { |pos| [pos, players.count { eligibility[it.player_id].include?(pos) }] }
    end

    # An open position slot (the scarcest), else an open flex slot that takes one of the player's
    # positions. Returns the position counted. Starters are held only to the league's own limits.
    def starter_slot(home, slots, open, remaining, totals)
      if (pos = scarcest(home.select { open[it].positive? }, remaining))
        open[pos] -= 1
        return pos
      end
      flex_slots.each do |flex, takes|
        next unless slots.include?(flex) && open.fetch(flex, 0).positive?

        pos = scarcest(home.select { takes.include?(it) && !limited?(it, totals) }, remaining)
        next unless pos

        open[flex] -= 1
        return pos
      end
      nil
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

    def row(blended, slots, replacement, by_year)
      pos = eligible_positions(slots).max_by { blended.projected_points - replacement.fetch(it) }
      goalie = game == :hockey && Array(slots).include?("G")
      fields = goalie ? goalie_fields(blended.player_id, by_year) : {flagged_seasons: short(by_year)}
      Row.new(player_id: blended.player_id, full_name: blended.full_name,
        projected_points: blended.projected_points, position: pos, replacement_points: replacement.fetch(pos),
        value: blended.projected_points - replacement.fetch(pos), games_played: by_year,
        missed_games: fields[:flagged_seasons].any?, games_override: blended.overrides, **fields)
    end

    # Roles, flags, rises and unconfirmed seasons for one goalie.
    def goalie_fields(player_id, by_year)
      roles = {}
      hurt = []
      unconfirmed = []
      by_year.each do |year, games|
        next unless games
        # A season missed entirely has no role: flag it, and don't read the return as a promotion.
        next hurt << year if games.zero?

        role, injured, confirmed = goalie_role(player_id, year, games)
        roles[year] = role
        hurt << year if injured
        unconfirmed << year unless confirmed
      end
      changes = role_changes(roles)
      {goalie_roles: roles, flagged_seasons: (hurt | changes[:down]).sort, role_up_seasons: changes[:up],
       unconfirmed_role_seasons: unconfirmed}
    end

    # [role, missed time as the team's starter?, read against teammates?]
    def goalie_role(player_id, year, games)
      share = games.to_f / season_games(year)
      role = share_role(share)
      own = own_season(player_id, year)
      return [role, false, false] unless own

      mates = @goalie_index.fetch(year, []).reject { it.equal?(own) }.select { (it.teams & own.teams).any? }
      partner = mates.any? { it.games_played.to_f / season_games(year) >= @goalie_roles.fetch(:shared) }
      leads = mates.any? && mates.all? { it.games_played < games }
      return [:starter, true, true] if role != :starter && !partner && leads

      [role, false, true]
    end

    def own_season(player_id, year)
      @goalie_index.fetch(year, []).find { it.player_id == player_id }
    end

    def share_role(share)
      if share >= @goalie_roles.fetch(:starter) then :starter
      elsif share >= @goalie_roles.fetch(:shared) then :shared
      else :backup
      end
    end

    # Games played in each history season before the one projected. A season with no line, after a
    # season the player has one for, was missed entirely: 0 games. Before the first line (a rookie)
    # it's left out.
    def games_by_year(blended, seasons, years)
      lines = seasons.to_h { [it.season, it.games_played] }
      first = lines.keys.min
      years.select { it < blended.season }.filter_map do |year|
        if lines.key?(year) then [year, lines[year]]
        elsif first && year > first then [year, 0]
        end
      end.to_h
    end

    # Seasons a role fell or rose from the season right before.
    def role_changes(roles)
      changes = {down: [], up: []}
      roles.each_cons(2) do |(year_before, before), (year, now)|
        next unless year == year_before + 1

        diff = ROLE_RANKS.fetch(now) <=> ROLE_RANKS.fetch(before)
        changes[:down] << year if diff.negative?
        changes[:up] << year if diff.positive?
      end
      changes
    end

    # Seasons under the threshold (scaled to the season's length) for a player who reached it in an
    # earlier season shown: a regular who missed time, not a depth player who never plays a full season.
    def short(by_year)
      full = SeasonGames::REFERENCE.fetch(game)
      regular = false
      by_year.filter_map do |year, games|
        next if games.nil?

        under = games < (@missed_games * season_games(year).to_f / full)
        flagged = year if under && regular
        regular ||= !under
        flagged
      end
    end
  end
end
