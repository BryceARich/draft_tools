# frozen_string_literal: true

module DraftTools
  module Web
    # Builds a league's {DraftReview} for one season from ESPN, with whatever cookies are configured
    # (ADR 0022). {DemoReviewSource} answers the same call from invented data.
    #
    # - **Picks:** +Drafts#history+ for a past season, +Drafts#fetch+ for the current one (ESPN's
    #   +leagueHistory+ has no entry for the season being played).
    # - **Teams, rules and the user's team:** +LeagueSettings#fetch+ and +Rosters#fetch+ for that
    #   season, which fall back to +leagueHistory+ themselves.
    # - **Points:** the season's actual stat lines from the player pool, rescored under that season's
    #   rules. Hockey uses ESPN's numbers here; the NHL override needs a league-wide player matcher,
    #   which nothing builds yet.
    # - **Goalie roles:** C2-04's ({ValueBoard#goalie_report}), from games played this season and the
    #   one before. Without the NHL join they come from each goalie's share of the season alone.
    #
    # The SWID is read only to find the user's team ({DraftReview.my_team_id}); it never reaches the
    # page, a log line or an error.
    class ReviewSource
      # ESPN numbers a hockey season by the year it ends, the player pool by the year it starts.
      START_YEAR_OFFSET = {hockey: 1, football: 0}.freeze

      # Hockey position IDs in ESPN's player pool.
      HOCKEY_POSITIONS = {1 => "C", 2 => "LW", 3 => "RW", 4 => "D", 5 => "G"}.freeze

      # @param client [#call] builds a +SportsIngest::ESPN::Read::Client+ for a game Symbol
      # @param pool [#call] builds a +SportsIngest::ESPN::Read::PlayerPool+ for a game Symbol
      # @param swid [#call] returns the configured SWID String, or +nil+
      def initialize(client: ->(game) { SportsIngest::ESPN::Read::Client.new(game: game) },
        pool: ->(game) { SportsIngest::ESPN::Read::PlayerPool.new(game: game) },
        swid: -> { SportsIngest.configuration.espn_swid&.reveal })
        @client = client
        @pool = pool
        @swid = swid
      end

      # A league's draft review for one season.
      #
      # @param game [Symbol] one of {Web::GAMES}
      # @param league_id [Integer] ESPN's league ID
      # @param season [Integer] ESPN's season ID
      # @param current [Boolean] whether +season+ is the one being played now
      # @return [DraftReview]
      # @raise [SportsIngest::NotFound] if the league has no draft for +season+
      # @raise [SportsIngest::AuthError] if the cookies are missing or ESPN rejects them
      # @raise [SportsIngest::Error] on any other failure reading ESPN
      # @example
      #   DraftTools::Web::ReviewSource.new.review(:hockey, 12_345, season: 2026, current: false).rows
      def review(game, league_id, season:, current:)
        client = @client.call(game)
        drafts = SportsIngest::ESPN::Read::Drafts.new(client: client)
        draft = current ? drafts.fetch(league_id, season: season) : drafts.history(league_id, season: season)
        settings = SportsIngest::ESPN::Read::LeagueSettings.new(client: client).fetch(league_id, season: season)
        rosters = SportsIngest::ESPN::Read::Rosters.new(client: client).fetch(league_id, season: season)
        start = season - START_YEAR_OFFSET.fetch(game)
        pool = @pool.call(game)
        lines = season_lines(pool, start)
        before = season_lines(pool, start - 1)
        rules = ScoringRules.from_settings(settings)
        players = players(game, before + lines)

        DraftReview.new(draft: draft, teams: settings[:teams], seasons: RescoreHistory.new(rules).rescore(lines),
          players: players, my_team_id: DraftReview.my_team_id(rosters, @swid.call), in_progress: current,
          goalie_roles: current ? {} : goalie_roles(settings, draft, players, lines, before, start))
      end

      # @return [Boolean] false: this source reads the user's own leagues
      def demo?
        false
      end

      private

      # A season's actual stat lines, by start year; none for a season ESPN doesn't keep.
      def season_lines(pool, start)
        pool.actual_stats(seasons: [start])
      rescue SportsIngest::NotFound
        []
      end

      # ESPN player ID => +{role:, dropped:, rose:}+ for each drafted goalie, for the season +start+.
      def goalie_roles(settings, draft, players, lines, before, start)
        board = ValueBoard.new(settings)
        games = (before + lines).group_by(&:player_id)
        draft.picks.filter_map do |pick|
          next unless players.dig(pick.player_id, :position) == DraftReview::GOALIE

          by_year = games.fetch(pick.player_id, []).to_h { |line| [line.season, line.stats["30"].to_i] }
          next if by_year.empty?

          by_year[start] ||= 0 # played the season before, not this one: missed it entirely

          report = board.goalie_report(pick.player_id, by_year)
          [pick.player_id, {role: report[:goalie_roles][start], dropped: report[:flagged_seasons].include?(start),
                            rose: report[:role_up_seasons].include?(start)}]
        end.to_h
      end

      def players(game, lines)
        lines.to_h do |line|
          position = (HOCKEY_POSITIONS[line.default_position_id] if game == :hockey)
          [line.player_id, {name: line.full_name, position: position}]
        end
      end
    end
  end
end
