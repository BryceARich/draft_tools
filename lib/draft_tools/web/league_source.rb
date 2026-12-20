# frozen_string_literal: true

module DraftTools
  module Web
    # The account's ESPN leagues, read through +SportsIngest::ESPN::Read::Leagues+ with whatever cookies
    # are configured (+SPORTS_INGEST_ESPN_S2+, +SPORTS_INGEST_ESPN_SWID+).
    #
    # A fresh reader is built for every call, because a reader keeps the account's league list for its
    # lifetime and the server runs for hours. Repeat reads within the library's cache TTL still come
    # from its cache.
    #
    # {DemoLeagueSource} answers the same two calls from invented data.
    class LeagueSource
      # @param reader [#call] builds a leagues reader for a game: takes the game Symbol and returns an
      #   object with +fetch(season:)+. Defaults to +SportsIngest::ESPN::Read::Leagues.new(game:)+.
      def initialize(reader: ->(game) { SportsIngest::ESPN::Read::Leagues.new(game: game) })
        @reader = reader
      end

      # Lists the account's leagues for one game and season.
      #
      # @param game [Symbol] one of {Web::GAMES}
      # @param season [Integer] ESPN's season ID
      # @return [Array<Hash{Symbol => Object}>] +:league_id+, +:name+ and +:size+ for each league
      # @raise [SportsIngest::AuthError] if the cookies are missing or ESPN rejects them
      # @raise [SportsIngest::Error] on any other failure reading ESPN
      # @example
      #   DraftTools::Web::LeagueSource.new.leagues(:hockey, season: 2027)
      def leagues(game, season:)
        @reader.call(game).fetch(season: season)
      end

      # Finds one of the account's leagues.
      #
      # @param game [Symbol] one of {Web::GAMES}
      # @param league_id [Integer] ESPN's league ID
      # @param season [Integer] ESPN's season ID
      # @return [Hash{Symbol => Object}, nil] the league as in {#leagues}, or +nil+ if the account
      #   isn't in it that season
      # @raise [SportsIngest::Error] as {#leagues}
      # @example
      #   DraftTools::Web::LeagueSource.new.league(:hockey, 12_345, season: 2027)
      def league(game, league_id, season:)
        leagues(game, season: season).find { |league| league[:league_id] == league_id }
      end

      # @return [Boolean] false: this source reads the user's own leagues
      def demo?
        false
      end
    end
  end
end
