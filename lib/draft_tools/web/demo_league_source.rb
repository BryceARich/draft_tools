# frozen_string_literal: true

require "json"

module DraftTools
  module Web
    # Invented leagues for +bin/server --demo+, read from a fixture in the repo. The fixture has the
    # shape +SportsIngest::ESPN::Read::Leagues#fetch+ returns, keyed by game, and every season sees the
    # same leagues. It needs no cookies and never touches the network.
    class DemoLeagueSource < LeagueSource
      # The invented leagues shipped with the app.
      FIXTURE = File.expand_path("demo/leagues.json", __dir__)

      # @param path [String] a JSON file: +{"hockey": [{"league_id": 1, "name": "...", "size": 10}], ...}+
      # @raise [Errno::ENOENT] if +path+ doesn't exist
      # @raise [JSON::ParserError] if it isn't JSON
      def initialize(path: FIXTURE)
        data = JSON.parse(File.read(path), symbolize_names: true)
        @leagues = GAMES.to_h { |game| [game, Array(data[game]).map(&:freeze).freeze] }
        super(reader: nil)
      end

      # Lists the invented leagues for a game; +season+ is ignored.
      #
      # @param game [Symbol] one of {Web::GAMES}
      # @param season [Integer] ESPN's season ID (unused)
      # @return [Array<Hash{Symbol => Object}>] +:league_id+, +:name+ and +:size+ for each league
      # @example
      #   DraftTools::Web::DemoLeagueSource.new.leagues(:hockey, season: 2027)
      def leagues(game, season:)
        @leagues.fetch(game, [])
      end

      # @return [Boolean] true: these leagues are invented
      def demo?
        true
      end
    end
  end
end
