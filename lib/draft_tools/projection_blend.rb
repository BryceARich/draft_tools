# frozen_string_literal: true

module DraftTools
  # One projected-points number per player: ESPN's projection for the season ahead blended with the
  # last few seasons' rescored actuals, each with a configurable weight (ADR 0004 in
  # +docs/adr/0004-projection-blend.md+).
  #
  # Every input is scored under the same {ScoringRules}, so the blend never mixes rule sets. A player
  # missing a component (a rookie has no history, a free agent may have no projection) is blended from
  # the components they do have, with the weights renormalised, so one absence doesn't drag the total
  # toward zero.
  #
  # @example Hockey draft board, this season's projection and the last 3 seasons
  #   rules = DraftTools::ScoringRules.from_json(File.read("rules.json"))
  #   pool = SportsIngest::ESPN::Read::PlayerPool.new(game: :hockey)
  #   blend = DraftTools::ProjectionBlend.new(rules, weights: {projection: 0.5, 1 => 0.3, 2 => 0.2})
  #   blend.from_pool(pool, nhl: nhl, player_map: map).first.projected_points # => 301.7
  class ProjectionBlend
    # Weights when none are given: the projection counts half, then the last three seasons fade out.
    DEFAULT_WEIGHTS = {projection: 0.5, 1 => 0.3, 2 => 0.15, 3 => 0.05}.freeze

    # One player's blended projection.
    #
    # @!attribute [r] player_id
    #   @return [Integer] ESPN's player ID
    # @!attribute [r] full_name
    #   @return [String]
    # @!attribute [r] season
    #   @return [Integer] the season being projected (start year)
    # @!attribute [r] projected_points
    #   @return [Float] the weighted average of the components the player has
    # @!attribute [r] components
    #   @return [Hash{Symbol, Integer => Float}] points of each component used: +:projection+ and
    #     seasons back (+1+ = the season before +season+)
    # @!attribute [r] weights
    #   @return [Hash{Symbol, Integer => Float}] each used component's share after renormalising; sums to 1
    # @!attribute [r] sources
    #   @return [Hash{Symbol, Integer => Symbol}] where each historical component's stats came from
    #     (+:nhl+ or +:espn+, see {RescoreHistory::Season#source}); the projection is always +:espn+
    # @!attribute [r] overrides
    #   @return [Hash{Integer => GamesOverrides::Override}, nil] season => the maintainer's choice for a
    #     season of this player's history that was rescaled or dropped (ADR 0041); +nil+ if none
    Blended = Struct.new(:player_id, :full_name, :season, :projected_points, :components, :weights, :sources, :overrides,
      keyword_init: true)

    # @return [ScoringRules]
    attr_reader :rules

    # @return [Hash{Symbol, Integer => Float}] +:projection+ and seasons back => weight
    attr_reader :weights

    # @param rules [ScoringRules] the rules every component is scored under
    # @param weights [Hash{Symbol, Integer => Numeric}] +:projection+ for ESPN's projection of the
    #   season, and positive Integers for seasons back (+1+ = last season). Weights need not sum to 1.
    # @raise [ArgumentError] for a bad key, a negative or non-numeric weight, or no positive weight
    def initialize(rules, weights: DEFAULT_WEIGHTS)
      @rules = rules
      @weights = validate(weights).freeze
    end

    # How many past seasons the weights reach back.
    #
    # @return [Integer] the largest seasons-back key with a positive weight; 0 if only the projection counts
    def lookback
      weights.select { |key, weight| key.is_a?(Integer) && weight.positive? }.keys.max || 0
    end

    # Blends already-rescored inputs.
    #
    # @param projected [Array<RescoreHistory::Season>] the projection for +season+, scored
    # @param history [Array<RescoreHistory::Season>] past seasons, scored; seasons that aren't
    #   weighted, or aren't before +season+, are ignored
    # @param season [Integer] the season being projected (start year)
    # @param overrides [GamesOverrides, nil] the maintainer's expected games for injured seasons
    # @return [Array<Blended>] one per player with at least one weighted component, best first.
    #   Nothing dated after +season+ is used: projections for other seasons are dropped, and so is
    #   history from +season+ or later, so a backtest board can't see the results it is tested against.
    def blend(projected:, history:, season:, overrides: nil)
      used = {}
      history, used = overrides.apply(history, season_games: ->(year) { SeasonGames.for(rules.game, year) }) if overrides
      by_player = Hash.new { |hash, id| hash[id] = {name: nil, points: {}, sources: {}} }
      projected.each { |s| add(by_player, s, :projection, :espn) if s.season == season }
      history.each do |s|
        back = season - s.season
        add(by_player, s, back, s.source) if back.positive? && weights.fetch(back, 0).positive?
      end
      rows = by_player.map { |id, data| row(id, data, season, used[id]) }.compact
      rows.sort_by { |blended| -blended.projected_points }
    end

    # Fetches the projection and the history the weights call for, rescores them and blends.
    # For hockey, pass +nhl+ and +player_map+ so history uses the NHL's numbers, as
    # {RescoreHistory#from_pool} does.
    #
    # @param pool [SportsIngest::ESPN::Read::PlayerPool] for the same game as the rules
    # @param season [Integer, nil] start year to project; the pool's current season by default
    # @param nhl [SportsIngest::NHL::SeasonStats, nil] hockey: canonical season tables
    # @param player_map [SportsIngest::ESPN::PlayerMap, nil] hockey: required with +nhl+
    # @param overrides [GamesOverrides, nil] see {#blend}
    # @return [Array<Blended>] see {#blend}
    # @raise [ArgumentError] as {RescoreHistory#from_pool} does
    # @raise [SportsIngest::ESPN::Read::NotFound] if ESPN keeps no data for a season
    def from_pool(pool, season: nil, nhl: nil, player_map: nil, overrides: nil)
      season ||= pool.current_season
      history_tool = RescoreHistory.new(rules)
      projected = weights.fetch(:projection, 0).positive? ? history_tool.rescore(pool.projected_stats(seasons: [season])) : []
      history = if lookback.positive?
        history_tool.from_pool(pool, seasons: ((season - lookback)...season).to_a, nhl: nhl, player_map: player_map)
      else
        []
      end
      blend(projected: projected, history: history, season: season, overrides: overrides)
    end

    private

    def validate(weights)
      raise ArgumentError, "weights must be a Hash, got #{weights.class}" unless weights.is_a?(Hash)

      weights.each do |key, weight|
        ok_key = key == :projection || (key.is_a?(Integer) && key.positive?)
        raise ArgumentError, "weight keys are :projection or seasons back (1, 2, ...), got #{key.inspect}" unless ok_key
        unless weight.is_a?(Numeric) && !weight.negative?
          raise ArgumentError, "weight for #{key.inspect} must be a number >= 0, got #{weight.inspect}"
        end
      end
      raise ArgumentError, "at least one weight must be positive" unless weights.values.any?(&:positive?)

      weights.transform_values(&:to_f)
    end

    def add(by_player, season, key, source)
      data = by_player[season.player_id]
      data[:name] ||= season.full_name
      data[:points][key] = season.points
      data[:sources][key] = source
    end

    # Only the overrides for a season the weights use (back from +season+); others changed nothing.
    def shown(overrides, season)
      return nil if overrides.nil?

      seen = overrides.select { |year, _| season > year && weights.fetch(season - year, 0).positive? }
      seen unless seen.empty?
    end

    def row(id, data, season, overrides)
      used = data[:points].select { |key, _| weights.fetch(key, 0).positive? }
      return nil if used.empty?

      total = used.keys.sum { weights.fetch(it) }
      shares = used.keys.to_h { [it, weights.fetch(it) / total] }
      Blended.new(player_id: id, full_name: data[:name], season: season,
        projected_points: used.sum { |key, points| points * shares.fetch(key) },
        components: used, weights: shares, sources: data[:sources].slice(*used.keys),
        overrides: shown(overrides, season))
    end
  end
end
