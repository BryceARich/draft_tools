# frozen_string_literal: true

require "json"

module DraftTools
  # What the maintainer expects of a player whose past season was cut short by injury: a full season,
  # a partial one of some games, or none (ADR 0041 in +docs/adr/0041-expected-games-override.md+).
  # It changes that season's input to the blend only; the projection is never touched.
  #
  # Choices live in a JSON file outside the repo, keyed by season then ESPN player ID, with nothing
  # else in it:
  #
  #   {"2025": {"3114727": {"setting": "partial", "games": 40}, "4233333": {"setting": "none"}}}
  #
  # @example
  #   overrides = DraftTools::GamesOverrides.from_env
  #   blend.blend(projected: projected, history: history, season: 2026, overrides: overrides)
  class GamesOverrides
    # Environment variable naming the local JSON file.
    ENV_VAR = "DRAFT_TOOLS_GAMES_OVERRIDES"

    # The settings a player can have.
    SETTINGS = %i[full partial none].freeze

    # One player's choice for one season.
    #
    # @!attribute [r] setting
    #   @return [Symbol] +:full+, +:partial+ or +:none+
    # @!attribute [r] games
    #   @return [Integer, nil] games expected: the season's length for +:full+, the number given for
    #     +:partial+, +nil+ for +:none+
    Override = Struct.new(:setting, :games, keyword_init: true)

    # Reads the file named by {ENV_VAR}; no variable or no file means no overrides.
    #
    # @param env [Hash] the environment
    # @return [GamesOverrides]
    # @raise [ArgumentError] if the file isn't valid, see {.from_json}
    def self.from_env(env = ENV)
      path = env[ENV_VAR].to_s
      (path.empty? || !File.file?(path)) ? new : from_json(File.read(path))
    end

    # @param text [String] the JSON described on the class
    # @return [GamesOverrides]
    # @raise [ArgumentError] for bad JSON, an unknown setting, or +partial+ without a positive +games+
    def self.from_json(text)
      data = JSON.parse(text)
      raise ArgumentError, "overrides must be a JSON object of seasons" unless data.is_a?(Hash)

      chosen = data.to_h do |season, players|
        raise ArgumentError, "season #{season} must map player IDs to choices" unless players.is_a?(Hash)

        [Integer(season), players.to_h { |id, choice| [Integer(id), parse(choice)] }]
      end
      new(chosen)
    rescue JSON::ParserError, TypeError => e
      raise ArgumentError, "bad overrides file: #{e.message}"
    end

    # @param choice [Hash]
    # @return [Override]
    def self.parse(choice)
      raise ArgumentError, "each choice needs a \"setting\"" unless choice.is_a?(Hash) && choice.key?("setting")

      setting = choice["setting"].to_s.to_sym
      raise ArgumentError, "setting must be one of #{SETTINGS.join(", ")}, got #{setting.inspect}" unless SETTINGS.include?(setting)

      games = choice["games"]
      if setting == :partial && !(games.is_a?(Integer) && games.positive?)
        raise ArgumentError, "partial needs a positive games number"
      end

      Override.new(setting: setting, games: (setting == :partial) ? games : nil)
    end
    private_class_method :parse

    # @param chosen [Hash{Integer => Hash{Integer => Override}}] season => player ID => choice
    def initialize(chosen = {})
      @chosen = chosen
    end

    # @return [Boolean] whether nobody is overridden
    def empty?
      @chosen.empty?
    end

    # @param player_id [Integer]
    # @param season [Integer] start year of the season that was cut short
    # @return [Override, nil]
    def for(player_id, season)
      @chosen.dig(season, player_id)
    end

    # Applies the choices to rescored history. +:none+ drops the season. +:full+ and +:partial+ rescale
    # its points to the games expected, by the points it scored per game played; a season with no
    # games played can't be rescaled and is left as it is.
    #
    # @param history [Array<RescoreHistory::Season>]
    # @param season_games [#call] given a season, its games per team (for +:full+)
    # @return [Array(Array<RescoreHistory::Season>, Hash{Integer => Hash{Integer => Override}})] the
    #   adjusted history, and the overrides used: player ID => season => choice
    def apply(history, season_games:)
      used = Hash.new { |hash, id| hash[id] = {} }
      adjusted = history.filter_map do |line|
        choice = self.for(line.player_id, line.season)
        next line unless choice

        applied = Override.new(setting: choice.setting,
          games: (choice.setting == :full) ? season_games.call(line.season) : choice.games)
        scaled = rescale(line, applied)
        used[line.player_id][line.season] = applied unless scaled.equal?(line)
        scaled
      end
      [adjusted, used]
    end

    private

    def rescale(line, choice)
      return nil if choice.setting == :none

      played = line.games_played.to_i
      return line unless played.positive?

      line.dup.tap do |scaled|
        scaled.points = line.points / played * choice.games
        scaled.games_played = choice.games
      end
    end
  end
end
