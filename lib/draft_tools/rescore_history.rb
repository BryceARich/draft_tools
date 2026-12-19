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
    Season = Struct.new(:player_id, :full_name, :season, :points, :by_stat, keyword_init: true)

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
      stats.each_with_object({}) do |(id, value), by_stat|
        abbrev = SportsIngest::ESPN::Read::StatIds.abbrev(rules.game, id.to_i)
        next unless abbrev

        points = value.to_f * rules.points(abbrev, slot: slot)
        by_stat[abbrev] = points unless points.zero?
      end
    end

    # Rescores player stat lines.
    #
    # @param lines [Array<SportsIngest::ESPN::Read::PlayerStats>]
    # @return [Array<Season>] in the order given
    # @raise [ArgumentError] if a line is for a different game than the rules
    def rescore(lines)
      lines.map do |line|
        raise ArgumentError, "#{line.full_name} is #{line.game}, rules are #{rules.game}" unless line.game == rules.game

        by_stat = score_stats(line.stats)
        Season.new(player_id: line.player_id, full_name: line.full_name, season: line.season,
          points: by_stat.values.sum, by_stat: by_stat)
      end
    end

    # Fetches the last +last+ seasons' actual stats and rescores them.
    #
    # @param pool [SportsIngest::ESPN::Read::PlayerPool] for the same game as the rules
    # @param last [Integer] how many seasons back; {DEFAULT_LOOKBACK} by default
    # @param seasons [Array<Integer>, nil] start years; overrides +last+
    # @return [Array<Season>] by season, oldest first
    # @raise [ArgumentError] for a bad +last+ or a game mismatch
    # @raise [SportsIngest::ESPN::Read::NotFound] if ESPN keeps no data for a season
    def from_pool(pool, last: DEFAULT_LOOKBACK, seasons: nil)
      rescore(seasons ? pool.actual_stats(seasons: seasons) : pool.actual_stats(last: last))
    end
  end
end
