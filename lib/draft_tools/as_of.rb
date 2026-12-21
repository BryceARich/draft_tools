# frozen_string_literal: true

require "date"

module DraftTools
  # A date the value board is built "as of": what a drafter could have known then (ADR 0023 in
  # +docs/adr/0023-as-of-board.md+). Only seasons already finished by the date count as history, and
  # the only projection is the one for the season about to start, which ESPN freezes before it
  # begins (ADR 0019). Anything dated later is dropped, never down-weighted.
  #
  # The date must fall in an offseason, after one season ends and before the next starts; mid-season
  # there is no draft to look back on, so it raises.
  #
  # @example The backtest board, drafted in September 2025
  #   as_of = DraftTools::AsOf.new(:hockey, Date.new(2025, 9, 15))
  #   as_of.season # => 2025
  #   blend.from_pool(pool, as_of: as_of, nhl: nhl, player_map: map)
  class AsOf
    # Month and day a season starts, in its start year. Placeholders: the NHL's opening night falls in
    # the first half of October, the NFL's in early September.
    SEASON_START = {hockey: [10, 1], football: [9, 1]}.freeze

    # Month and day a season is finished, in the year after it starts: the Stanley Cup final and
    # the Super Bowl are both done by then. Placeholders.
    SEASON_END = {hockey: [7, 1], football: [3, 1]}.freeze

    # What a board was built from, for showing beside it.
    #
    # @!attribute [r] date
    #   @return [Date]
    # @!attribute [r] season
    #   @return [Integer] the season being drafted (start year)
    # @!attribute [r] history_seasons
    #   @return [Array<Integer>] start years of the past seasons that fed at least one player, oldest first
    # @!attribute [r] projection_season
    #   @return [Integer, nil] the season whose preseason projection fed at least one player
    # @!attribute [r] projection_source
    #   @return [Symbol, nil] +:espn_preseason+ when a projection was used (ADR 0019)
    Inputs = Struct.new(:date, :season, :history_seasons, :projection_season, :projection_source, keyword_init: true)

    # @return [Symbol] +:hockey+ or +:football+
    attr_reader :game

    # @return [Date]
    attr_reader :date

    # @return [Integer] the season being drafted (start year)
    attr_reader :season

    # @param game [Symbol] +:hockey+ or +:football+
    # @param date [Date] a day in the offseason before the draft
    # @raise [ArgumentError] for an unknown game, or a date during a season
    def initialize(game, date)
      raise ArgumentError, "unknown game #{game.inspect}" unless SEASON_START.key?(game)

      @game = game
      @date = date
      @season = [date.year - 1, date.year].find { |year| finished?(year - 1) && date < start_date(year) }
      raise ArgumentError, "#{date} is during a #{game} season; pick a date in the offseason" unless @season
    end

    # Whether a season was over by the date.
    #
    # @param year [Integer] start year
    # @return [Boolean]
    def finished?(year)
      month, day = SEASON_END.fetch(game)
      date >= Date.new(year + 1, month, day)
    end

    # The most recent finished seasons.
    #
    # @param lookback [Integer] how many
    # @return [Array<Integer>] start years, oldest first
    def history_seasons(lookback)
      ((season - lookback)...season).to_a
    end

    # Drops history that wasn't finished by the date.
    #
    # @param seasons [Array<RescoreHistory::Season>]
    # @return [Array<RescoreHistory::Season>]
    def history(seasons)
      seasons.select { finished?(it.season) }
    end

    # Drops projections for any season but the one being drafted.
    #
    # @param seasons [Array<RescoreHistory::Season>]
    # @return [Array<RescoreHistory::Season>]
    def projections(seasons)
      seasons.select { it.season == season }
    end

    # Which inputs a board used.
    #
    # @param blended [Array<ProjectionBlend::Blended>] the players on the board
    # @return [Inputs]
    def inputs(blended)
      keys = blended.flat_map { it.components.keys }.uniq
      projected = keys.include?(:projection)
      Inputs.new(date: date, season: season, history_seasons: keys.grep(Integer).map { season - it }.sort,
        projection_season: projected ? season : nil, projection_source: projected ? :espn_preseason : nil)
    end

    private

    def start_date(year)
      month, day = SEASON_START.fetch(game)
      Date.new(year, month, day)
    end
  end
end
