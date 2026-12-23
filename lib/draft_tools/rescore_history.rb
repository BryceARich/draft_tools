# frozen_string_literal: true

module DraftTools
  # Fantasy points for past seasons under this year's rules: each player's actual stat lines from
  # ESPN's player pool, scored with a {ScoringRules} (ADR 0003 in +docs/adr/0003-rescore-history.md+).
  #
  # The result is one {Season} per player per season, so later steps can blend and project from it.
  # The total is the sum of stat value times points, the same as the "TOT" column in the position
  # tabs of the FantasyDraft2026 sheet.
  #
  # @example Last 3 seasons under this year's rules
  #   rules = DraftTools::ScoringRules.from_json(File.read("rules.json"))
  #   pool = SportsIngest::ESPN::Read::PlayerPool.new(game: rules.game)
  #   DraftTools::RescoreHistory.new(rules).from_pool(pool).first.points # => 312.4
  class RescoreHistory
    # How many past seasons the app looks back when nothing else is set.
    DEFAULT_LOOKBACK = 3

    # One player's rescored season.
    #
    # @!attribute [r] player_id
    #   @return [Integer] ESPN's player ID
    # @!attribute [r] full_name
    #   @return [String]
    # @!attribute [r] season
    #   @return [Integer] the season's start year
    # @!attribute [r] points
    #   @return [Float] total fantasy points under the rules
    # @!attribute [r] by_stat
    #   @return [Hash{String => Float}] stat abbreviation => points it contributed (nonzero only)
    # @!attribute [r] source
    #   @return [Symbol] +:espn+ (every stat from ESPN) or +:nhl+ (stats the NHL publishes taken
    #     from the NHL, the rest from ESPN)
    # @!attribute [r] games_played
    #   @return [Integer, nil] games played that season: the NHL's number for hockey when it matched,
    #     else ESPN's +GP+; +nil+ when unknown
    # @!attribute [r] points_per_game
    #   @return [Float, nil] +points / games_played+, +nil+ when games played is 0 or unknown. An extra
    #     data point only: +points+ is never prorated.
    Season = Struct.new(:player_id, :full_name, :season, :points, :by_stat, :source, :games_played,
      :points_per_game, keyword_init: true)

    # NHL season-table fields that stand in for ESPN's hockey stats, by ESPN abbreviation. The NHL
    # is the canonical source (ADR 0003), so these replace ESPN's numbers. Anything it doesn't
    # publish (hits, blocks, faceoff counts, shifts) stays ESPN's.
    NHL_FIELDS = {
      "GP" => :games_played, "G" => :goals, "A" => :assists, "PTS" => :points, "+/-" => :plus_minus,
      "PIM" => :pim, "PPG" => :power_play_goals, "PPP" => :power_play_points, "SHG" => :shorthanded_goals,
      "SHP" => :shorthanded_points, "GWG" => :game_winning_goals, "SOG" => :shots,
      "GS" => :games_started, "W" => :wins, "L" => :losses, "OTL" => :ot_losses, "SO" => :shutouts,
      "GA" => :goals_against, "SA" => :shots_against, "MIN" => :toi_seconds
    }.freeze

    # @return [ScoringRules]
    attr_reader :rules

    # @param rules [ScoringRules] the rules to score every season under
    def initialize(rules)
      @rules = rules
    end

    # Scores one raw stat line.
    #
    # @param stats [Hash{String, Integer => Numeric}] ESPN stat IDs and values, as on +PlayerStats#stats+
    # @param slot [String, nil] a lineup slot whose scoring override applies, such as +"D/ST"+
    # @return [Hash{String => Float}] stat abbreviation => points; stats the rules don't score are left out
    def score_stats(stats, slot: nil)
      score_abbrevs(abbrev_values(stats), slot: slot)
    end

    # Scores values already keyed by stat abbreviation.
    #
    # @param values [Hash{String => Numeric}] abbreviation => value
    # @param slot [String, nil]
    # @return [Hash{String => Float}] abbreviation => points, nonzero only
    def score_abbrevs(values, slot: nil)
      values.each_with_object({}) do |(abbrev, value), by_stat|
        points = value.to_f * rules.points(abbrev, slot: slot)
        by_stat[abbrev] = points unless points.zero?
      end
    end

    # Rescores player stat lines.
    #
    # @param lines [Array<SportsIngest::ESPN::Read::PlayerStats>]
    # @param nhl_lines [Hash{Array(Integer, Integer) => SportsIngest::NHL::SeasonTotal}, nil]
    #   NHL rows by +[ESPN player ID, season]+, from {#nhl_index}; hockey only
    # @return [Array<Season>] in the order given. A player who can fill only one lineup slot, such as a
    #   football D/ST, is scored with that slot's overrides; everyone else with the league-wide points
    #   (ADR 0089 in +docs/adr/0089-single-slot-players-use-slot-scoring.md+)
    # @raise [ArgumentError] if a line is for a different game than the rules
    def rescore(lines, nhl_lines: nil)
      lines.map do |line|
        raise ArgumentError, "#{line.full_name} is #{line.game}, rules are #{rules.game}" unless line.game == rules.game

        values = abbrev_values(line.stats)
        source = :espn
        if (nhl = nhl_lines && nhl_lines[[line.player_id, line.season]])
          values = values.merge(nhl_values(nhl))
          source = :nhl
        end
        by_stat = score_abbrevs(values, slot: season_slot(line))
        points = by_stat.values.sum
        games = values["GP"]&.to_i
        Season.new(player_id: line.player_id, full_name: line.full_name, season: line.season,
          points: points, by_stat: by_stat, source: source, games_played: games,
          points_per_game: (points / games if games&.positive?))
      end
    end

    # Fetches the last +last+ seasons' actual stats and rescores them. For hockey, pass +nhl+ and
    # +player_map+ so the stats the NHL publishes come from the NHL, not ESPN.
    #
    # @param pool [SportsIngest::ESPN::Read::PlayerPool] for the same game as the rules
    # @param last [Integer] how many seasons back; {DEFAULT_LOOKBACK} by default
    # @param seasons [Array<Integer>, nil] start years; overrides +last+
    # @param nhl [SportsIngest::NHL::SeasonStats, nil] hockey: the canonical season tables
    # @param player_map [SportsIngest::ESPN::PlayerMap, nil] hockey: joins ESPN players to NHL IDs;
    #   required with +nhl+
    # @return [Array<Season>] by season, oldest first
    # @raise [ArgumentError] for a bad +last+, a game mismatch, or +nhl+ without +player_map+
    # @raise [SportsIngest::ESPN::Read::NotFound] if ESPN keeps no data for a season
    def from_pool(pool, last: DEFAULT_LOOKBACK, seasons: nil, nhl: nil, player_map: nil)
      raise ArgumentError, "nhl needs a player_map" if nhl && !player_map
      raise ArgumentError, "NHL stats are for hockey rules" if nhl && rules.game != :hockey

      lines = seasons ? pool.actual_stats(seasons: seasons) : pool.actual_stats(last: last)
      return rescore(lines) unless nhl

      rescore(lines, nhl_lines: nhl_index(lines, nhl, player_map))
    end

    # Joins ESPN lines to the NHL's regular-season rows by canonical player ID. A player the map
    # can't match keeps ESPN's numbers (the +source+ on the result says so).
    #
    # @param lines [Array<SportsIngest::ESPN::Read::PlayerStats>]
    # @param nhl [SportsIngest::NHL::SeasonStats]
    # @param player_map [SportsIngest::ESPN::PlayerMap]
    # @return [Hash{Array(Integer, Integer) => SportsIngest::NHL::SeasonTotal}] by +[ESPN player ID, season]+
    def nhl_index(lines, nhl, player_map)
      years = lines.map(&:season).uniq
      rows = (nhl.skaters(seasons: years) + nhl.goalies(seasons: years))
        .to_h { |row| [[row.player_id.to_s, row.stats.season], row] }
      lines.zip(player_map.match_all(lines)).each_with_object({}) do |(line, match), index|
        next unless match.matched?

        row = rows[[match.ref.canonical_id.to_s, line.season]]
        index[[line.player_id, line.season]] = row if row
      end
    end

    private

    # Lineup slots that hold a player without scoring, so they don't count as a second slot.
    NON_SCORING_SLOTS = %w[BE IR].freeze

    # The slot whose scoring overrides apply to a line, or nil. That is the player's position when
    # the rules override it and no other scoring slot takes the player (ADR 0089).
    def season_slot(line)
      return if rules.scoring_by_slot.empty? || line.default_position_id.nil? || line.eligible_slots.empty?

      position = SportsIngest::ESPN::Read::Positions.name_for(line.game, line.default_position_id)
      return unless rules.scoring_by_slot.key?(position)

      (line.eligible_slots - NON_SCORING_SLOTS - [position]).empty? ? position : nil
    end

    # ESPN stat IDs => abbreviations; IDs the library has no name for are dropped.
    def abbrev_values(stats)
      stats.each_with_object({}) do |(id, value), values|
        abbrev = SportsIngest::ESPN::Read::StatIds.abbrev(rules.game, id.to_i)
        values[abbrev] = value if abbrev
      end
    end

    # The NHL's values by ESPN abbreviation, including the stats ESPN derives from them
    # (power-play and short-handed assists, saves).
    def nhl_values(row)
      stat = row.stats
      values = NHL_FIELDS.to_h { |abbrev, field| [abbrev, stat.public_send(field)] }.compact
      values["PPA"] = values["PPP"] - values["PPG"] if values["PPP"] && values["PPG"]
      values["SHA"] = values["SHP"] - values["SHG"] if values["SHP"] && values["SHG"]
      values["SV"] = values["SA"] - values["GA"] if values["SA"] && values["GA"]
      values
    end
  end
end
