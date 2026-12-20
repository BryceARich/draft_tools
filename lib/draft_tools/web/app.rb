# frozen_string_literal: true

require "roda"

module DraftTools
  module Web
    # The Roda app (ADR 0020). Build one with {.build}; it takes its league source as an argument, so
    # specs and demo mode swap it out.
    #
    # Routes:
    # - +/+ lists the leagues by game.
    # - +/leagues/:game/:league_id+ shows the selected league, with the switcher as a nav. Later pages
    #   nest under it and get the league already loaded.
    # - +?season=+ on either picks an ESPN season ID instead of the current one ({Season.current}).
    #
    # ESPN errors render as pages that never show a cookie, an error message or a stack trace.
    class App < Roda
      # The only Host names the app answers to. Anything else is refused, so a web page can't reach
      # the server through DNS rebinding and read the user's leagues.
      LOCAL_HOSTS = %w[127.0.0.1 localhost [::1]].freeze

      # What each game is called on the page.
      GAME_NAMES = {hockey: "Hockey", football: "Football"}.freeze

      plugin :render, engine: "erb", escape: true, views: File.expand_path("views", __dir__)
      plugin :public, root: File.expand_path("public", __dir__)
      plugin :halt
      plugin :not_found do
        view "not_found", locals: {message: "There's no such page."}
      end
      plugin :error_handler do |error|
        # The class and backtrace go to the server's log; the message stays out, in case it ever
        # carries something secret. The page shows neither.
        warn "draft_tools: #{error.class}\n  #{Array(error.backtrace).first(5).join("\n  ")}"
        response.status = 500
        view "error", locals: {title: "Something went wrong", kind: :internal}
      end

      # Builds an app that reads leagues from +source+.
      #
      # @param source [LeagueSource] where leagues come from ({DemoLeagueSource} for demo mode)
      # @param today [#call] returns today's Date, for the current season
      # @return [Class<App>] a Rack app
      # @example
      #   run DraftTools::Web::App.build(source: DraftTools::Web::DemoLeagueSource.new)
      def self.build(source:, today: -> { Date.today })
        Class.new(self) do
          opts[:source] = source
          opts[:today] = today
        end
      end

      route do |r|
        r.halt([403, {"content-type" => "text/plain"}, ["Only 127.0.0.1 or localhost.\n"]]) unless local_host?

        r.public

        r.root do
          view "index", locals: {sections: sections}
        end

        r.on "leagues", String, Integer do |game_name, league_id|
          game = GAMES.find { |g| g.to_s == game_name }
          r.halt(not_found_page("There's no game called #{game_name}.")) unless game

          season = season_for(game)
          league = read(game, season) { source.league(game, league_id, season: season) }
          r.halt(not_found_page("Your account isn't in #{GAME_NAMES[game]} league #{league_id} " \
            "for season #{season}.")) unless league

          r.is do
            r.get do
              view "league", locals: {game: game, season: season, league: league, sections: sections}
            end
          end
        end
      end

      # @return [LeagueSource] where this app's leagues come from
      def source
        opts[:source]
      end

      # @return [Boolean] whether the app serves invented demo leagues
      def demo?
        source.demo?
      end

      # @param game [Symbol]
      # @return [String] what the page calls +game+
      def game_name(game)
        GAME_NAMES.fetch(game)
      end

      # @param game [Symbol]
      # @param league [Hash] a league from the source
      # @return [String] the league page's path, keeping a +?season=+ override
      def league_path(game, league)
        path = "/leagues/#{game}/#{league[:league_id]}"
        season_param ? "#{path}?season=#{season_param}" : path
      end

      private

      def local_host?
        LOCAL_HOSTS.include?(request.host.to_s.downcase)
      end

      # One entry per game: its season and leagues, or the error reading them. Each game fails on its
      # own, so an error reading football still lists hockey.
      def sections
        @sections ||= GAMES.map do |game|
          season = season_for(game)
          begin
            {game: game, season: season, leagues: source.leagues(game, season: season)}
          rescue SportsIngest::Error => e
            {game: game, season: season, error: error_kind(e)}
          end
        end
      end

      # Runs the block; an ESPN error halts with an error page.
      def read(game, season)
        yield
      rescue SportsIngest::Error => e
        kind = error_kind(e)
        response.status = (kind == :auth) ? 401 : 502
        request.halt(view("error", locals: {title: "#{game_name(game)} #{season}", kind: kind}))
      end

      def error_kind(error)
        error.is_a?(SportsIngest::AuthError) ? :auth : :espn
      end

      def not_found_page(message)
        response.status = 404
        view("not_found", locals: {message: message})
      end

      def season_for(game)
        season_param || Season.current(game, opts[:today].call)
      end

      def season_param
        value = request.params["season"].to_s
        value.to_i if value.match?(/\A[1-9]\d{3}\z/)
      end

      # Which ESPN cookies aren't set, by environment variable name. Never their values.
      def missing_cookies
        config = SportsIngest.configuration
        {"SPORTS_INGEST_ESPN_S2" => config.espn_s2, "SPORTS_INGEST_ESPN_SWID" => config.espn_swid}
          .select { |_name, value| value.nil? }.keys
      end
    end
  end
end
