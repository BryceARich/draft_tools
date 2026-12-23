# frozen_string_literal: true

require "roda"
require "uri"

module DraftTools
  module Web
    # The Roda app (ADR 0020). Build one with {.build}; it takes its league source as an argument, so
    # specs and demo mode swap it out.
    #
    # Routes:
    # - +/+ lists the leagues by game.
    # - +/leagues/:game/:league_id+ shows the selected league, with the switcher as a nav. Later pages
    #   nest under it and get the league already loaded.
    # - +/leagues/:game/:league_id/draft-review+ reviews a season's draft (ADR 0022), opening on the
    #   last completed season.
    # - +/leagues/:game/:league_id/draft-board+ is the live draft board (ADR 0007): mark picks, see the best
    #   left overall and for the slots your team needs, run a mock draft. Its +POST+ routes are +pick+,
    #   +undo+, +auto+, +team+, +reset+, +refresh+ (rebuilds the snapshot from ESPN in the background, ADR 0007),
    #   +refresh-order+ (re-reads the draft order from ESPN) and +randomize-order+ (a mock's shuffle, ADR 0079).
    #   It works from a saved snapshot, with the network off.
    # - +?season=+ on any of them picks an ESPN season ID instead of the current one ({Season.current}).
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
      # @param reviews [ReviewSource, DemoReviewSource] where draft reviews come from; the live
      #   {ReviewSource} by default
      # @param today [#call] returns today's Date, for the current season
      # @return [Class<App>] a Rack app
      # @example
      #   run DraftTools::Web::App.build(source: DraftTools::Web::DemoLeagueSource.new,
      #     reviews: DraftTools::Web::DemoReviewSource.new)
      # @param sessions [DraftSessions] the live board's drafts; one over {SnapshotStore.default_dir} by default
      def self.build(source:, reviews: ReviewSource.new, today: -> { Date.today }, sessions: nil)
        sessions ||= DraftSessions.new(store: SnapshotStore.new, reviews: reviews)
        Class.new(self) do
          opts[:source] = source
          opts[:reviews] = reviews
          opts[:today] = today
          opts[:sessions] = sessions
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
          league = find_league(game, league_id, season)
          r.halt(not_found_page("Your account isn't in #{GAME_NAMES[game]} league #{league_id} " \
            "for season #{season}.")) unless league

          r.is do
            r.get do
              view "league", locals: {game: game, season: season, league: league, sections: sections}
            end
          end

          r.get "draft-review" do
            review_page(game, league)
          end

          r.on "draft-board" do
            r.is do
              r.get { draft_board_page(game, league) }
            end
            r.post do
              r.halt([403, {"content-type" => "text/plain"}, ["Cross-site request refused.\n"]]) if cross_site?
              r.post("pick") { draft_board_act(game, league, :pick) }
              r.post("undo") { draft_board_act(game, league, :undo) }
              r.post("auto") { draft_board_act(game, league, :auto) }
              r.post("team") { draft_board_act(game, league, :team) }
              r.post("reset") { draft_board_act(game, league, :reset) }
              r.post("refresh") { draft_board_act(game, league, :refresh) }
              r.post("refresh-order") { draft_board_act(game, league, :refresh_order) }
              r.post("randomize-order") { draft_board_act(game, league, :randomize_order) }
              r.post("espn-order") { draft_board_act(game, league, :restore_espn_order) }
            end
          end

          r.get "backtest" do
            backtest_page(game, league)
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
      # @return [String] the league page's path, keeping the +?hockey_season=+ or +?football_season=+ for
      #   its game, or else a +?season=+ override
      def league_path(game, league)
        path = "/leagues/#{game}/#{league[:league_id]}"
        if game_season_param(game) then "#{path}?#{game}_season=#{game_season_param(game)}"
        elsif season_param then "#{path}?season=#{season_param}"
        else path
        end
      end

      # @param game [Symbol]
      # @param season [Integer] ESPN's season ID
      # @return [String] the leagues page showing +season+ for +game+, the other game's season kept
      def season_path(game, season)
        query = GAMES.to_h { |g| ["#{g}_season", game_season_param(g)] }.merge("season" => season_param)
        query["#{game}_season"] = (season == Season.current(game, opts[:today].call)) ? nil : season
        "/?#{URI.encode_www_form(query.compact)}"
      end

      # @param game [Symbol]
      # @return [Array<Integer>] the seasons the switcher links for +game+: every one from the current season
      #   back to {Season::FIRST_SEASON}, and the one shown if it is outside them
      def season_choices(game)
        current = Season.current(game, opts[:today].call)
        ((Season::FIRST_SEASON..current).to_a | [season_for(game)]).sort.reverse
      end

      # @param game [Symbol]
      # @param season [Integer] ESPN's season ID
      # @return [String] how people write the season: "2025-26" for hockey, "2026" for football
      def season_label(game, season)
        (game == :hockey) ? format("%d-%02d", season - 1, season % 100) : season.to_s
      end

      # @param game [Symbol]
      # @param league [Hash]
      # @param season [Integer, nil] ESPN's season ID; +nil+ for the page's default season
      # @param mine [Boolean] only the user's picks
      # @return [String] the draft review's path
      def review_path(game, league, season: nil, mine: false)
        query = {"season" => season || game_season_param(game), "team" => ("mine" if mine)}.compact
        path = "/leagues/#{game}/#{league[:league_id]}/draft-review"
        query.empty? ? path : "#{path}?#{URI.encode_www_form(query)}"
      end

      # @param game [Symbol]
      # @param league [Hash]
      # @return [String] the backtest page's path
      def backtest_path(game, league)
        path = "/leagues/#{game}/#{league[:league_id]}/backtest"
        game_season_param(game) ? "#{path}?season=#{game_season_param(game)}" : path
      end

      # @param game [Symbol]
      # @param league [Hash]
      # @param action [String, nil] a +POST+ action such as +"pick"+; none for the page itself
      # @return [String] the live draft board's path
      def draft_board_path(game, league, action = nil)
        base = "/leagues/#{game}/#{league[:league_id]}/draft-board"
        action ? "#{base}/#{action}" : base
      end

      private

      def reviews
        opts[:reviews]
      end

      # The league from the account's list for +season+. ESPN's list of an account's leagues may hold
      # only the seasons it's in now, so a past season falls back to the current season's list.
      def find_league(game, league_id, season)
        league = read(game, season) { source.league(game, league_id, season: season) }
        current = Season.current(game, opts[:today].call)
        return league if league || season >= current

        read(game, current) { source.league(game, league_id, season: current) }
      end

      # The draft review for the +?season=+ asked for, or the last completed season.
      def review_page(game, league)
        current = Season.current(game, opts[:today].call)
        season = season_param || (current - 1)
        season = current if season > current
        mine = request.params["team"] == "mine"
        review = read(game, season) do
          reviews.review(game, league[:league_id], season: season, current: season == current)
        rescue SportsIngest::NotFound
          nil # the league has no draft that season: the page says so
        rescue ScoringRules::UnsupportedFormat
          request.halt(unsupported_format_page)
        end
        view "draft_review", locals: {game: game, league: league, season: season, current: current,
                                      review: review, mine: mine}
      end

      # The backtest for the +?season+ asked for, or the last completed season (ADR 0024).
      def backtest_page(game, league)
        current = Season.current(game, opts[:today].call)
        season = [season_param || (current - 1), current].min
        report = read(game, season) do
          reviews.backtest(game, league[:league_id], season: season)
        rescue SportsIngest::NotFound
          nil
        rescue ScoringRules::UnsupportedFormat
          request.halt(unsupported_format_page)
        rescue ValueBoard::PoolTooSmall
          request.halt(not_found_page("ESPN's player list for that season is incomplete, so the board can't be built."))
        end
        view "backtest", locals: {game: game, league: league, season: season, report: report}
      end

      # The live board: the saved snapshot's draft, or a page saying there is none (offline, none saved).
      def draft_board_page(game, league)
        season = board_season(game)
        session = board_session(game, league, season)
        query = request.params["q"].to_s.strip
        view "draft_board", locals: {game: game, league: league, season: season, session: session, query: query,
                                     refresh: refresh_mode, view: board_view,
                                     error: request.params["error"] || session&.notice}
      end

      # +:hidden+ offline, +:disabled+ in the demo, otherwise +:enabled+: the Refresh data button.
      def refresh_mode
        sessions = opts[:sessions]
        return :hidden if sessions.offline?

        sessions.demo? ? :disabled : :enabled
      end

      # +"list"+ for the single best-available table, otherwise the per-position columns (#73).
      def board_view
        (request.params["view"] == "list") ? "list" : "columns"
      end

      # The view and search to carry through a pick, so the user stays where they were.
      def board_view_params
        {"view" => ((board_view == "list") ? "list" : nil), "q" => request.params["q"].to_s.strip.then { it.empty? ? nil : it }}.compact
      end

      # The live board only ever shows the current season's draft: the season picker is for browsing past
      # reviews and backtests, not for a draft in progress.
      def board_season(game)
        Season.current(game, opts[:today].call)
      end

      # The draft session for the board's page and its buttons; an ESPN or league problem shows a page.
      def board_session(game, league, season)
        read(game, season) do
          opts[:sessions].fetch(game, league, season)
        rescue ScoringRules::UnsupportedFormat
          request.halt(unsupported_format_page)
        rescue ValueBoard::PoolTooSmall
          request.halt(not_found_page("ESPN's player list for that season is incomplete, so the board can't be built."))
        end
      end

      # Runs one live-board action and goes back to the board; a refused action says why there.
      def draft_board_act(game, league, action)
        sessions = opts[:sessions]
        session = board_session(game, league, board_season(game)) or request.halt(not_found_page("No snapshot saved for this league."))
        params = request.params
        begin
          case action
          when :pick then sessions.pick(session, Integer(params["player_id"]))
          when :undo then sessions.undo(session)
          when :reset then sessions.reset(session)
          when :refresh then sessions.refresh(session, game, league, board_season(game))
          when :refresh_order then sessions.refresh_order(session, game, league, board_season(game))
          when :randomize_order then sessions.randomize_order(session)
          when :restore_espn_order then sessions.restore_espn_order(session)
          when :team then sessions.choose_team(session, Integer(params["team_id"]))
          when :auto then sessions.auto(session, params.fetch("strategy", "best_overall").to_s.to_sym)
          end
        rescue ArgumentError, TypeError => e
          return request.redirect("#{draft_board_path(game, league)}?#{URI.encode_www_form(board_view_params.merge("error" => e.message))}", 303)
        rescue SystemCallError, IOError
          warn "draft_tools: #{action} could not save"
          message = if %i[refresh_order randomize_order restore_espn_order].include?(action)
            "That could not be saved to disk, so nothing changed."
          else
            "The change was made, but it could not be saved to disk, so it will be lost if the server restarts."
          end
          return request.redirect("#{draft_board_path(game, league)}?#{URI.encode_www_form(board_view_params.merge("error" => message))}", 303)
        end
        extra = URI.encode_www_form(board_view_params)
        request.redirect(draft_board_path(game, league) + (extra.empty? ? "" : "?#{extra}"), 303)
      end

      # A POST from another site's page: browsers say so in Sec-Fetch-Site, and always send Origin on one.
      def cross_site?
        return true if request.env["HTTP_SEC_FETCH_SITE"] == "cross-site"

        origin = request.env["HTTP_ORIGIN"]
        origin && URI(origin).host.to_s.downcase.then { |host| !LOCAL_HOSTS.include?(host) && !LOCAL_HOSTS.include?("[#{host}]") }
      rescue URI::InvalidURIError
        true
      end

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

      def unsupported_format_page
        response.status = 422
        view("not_found", locals: {message: "This league isn't scored by points. Only points leagues are " \
          "supported for now (categories leagues come later)."})
      end

      def not_found_page(message)
        response.status = 404
        view("not_found", locals: {message: message})
      end

      def season_for(game)
        game_season_param(game) || season_param || Season.current(game, opts[:today].call)
      end

      # The +?hockey_season=+ or +?football_season=+ for one game, when it is a year.
      def game_season_param(game)
        value = request.params["#{game}_season"].to_s
        value.to_i if value.match?(/\A[1-9]\d{3}\z/)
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
