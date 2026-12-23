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
    # - **Football (ADR 0025):** the same reads, with games played from stat 210, positions from
    #   +Positions+ (QB, RB, WR, TE, K, D/ST), no goalie roles and no calibration (it was fitted on
    #   hockey), and the missed-time threshold scaled to the season's length.
    # - **Goalie roles:** C2-04's ({ValueBoard#goalie_report}), from games played this season and the
    #   one before. Without the NHL join they come from each goalie's share of the season alone.
    #
    # The SWID is read only to find the user's team ({DraftReview.my_team_id}); it never reaches the
    # page, a log line or an error.
    class ReviewSource
      # ESPN numbers a hockey season by the year it ends, the player pool by the year it starts.
      START_YEAR_OFFSET = {hockey: 1, football: 0}.freeze

      # The stat ESPN keeps games played under, by game (hockey 30, football 210).
      GAMES_PLAYED_STAT = {hockey: "30", football: "210"}.freeze

      # @param client [#call] builds a +SportsIngest::ESPN::Read::Client+ for a game Symbol
      # @param pool [#call] builds a +SportsIngest::ESPN::Read::PlayerPool+ for a game Symbol
      # @param swid [#call] returns the configured SWID String, or +nil+
      # @param board_options [Hash] extra {ValueBoard} options for the board, such as +availability:+ (hockey only)
      # @param fresh_client [#call] like +client+ but reading ESPN directly, past the gem's raw cache and
      #   its stale-on-error fallback; used for a refresh
      # @param fresh_pool [#call] like +pool+, over the +fresh_client+
      def initialize(client: ->(game) { SportsIngest::ESPN::Read::Client.new(game: game) },
        pool: ->(game) { SportsIngest::ESPN::Read::PlayerPool.new(game: game) },
        swid: -> { SportsIngest.configuration.espn_swid&.reveal },
        fresh_client: ->(game) {
          SportsIngest::ESPN::Read::Client.new(game: game, http: SportsIngest::HTTP::Client.new(source: :espn))
        },
        fresh_pool: nil, board_options: {})
        @board_options = board_options
        @client = client
        @pool = pool
        @swid = swid
        @fresh_client = fresh_client
        @fresh_pool = fresh_pool || ->(game) { SportsIngest::ESPN::Read::PlayerPool.new(game: game, client: @fresh_client.call(game)) }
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
        hockey = game == :hockey
        before = hockey ? season_lines(pool, start - 1) : []
        rules = ScoringRules.from_settings(settings)
        players = players(game, before + lines)

        DraftReview.new(draft: draft, teams: settings[:teams], seasons: RescoreHistory.new(rules).rescore(lines),
          players: players, my_team_id: DraftReview.my_team_id(rosters, @swid.call), in_progress: current,
          goalie_roles: (current || !hockey) ? {} : goalie_roles(settings, draft, players, lines, before, start),
          missed_games: DraftReview.missed_games_for(game, start))
      end

      # A league's backtest for one past season (ADR 0024): the board built from what was known before
      # that season (ESPN's preseason projection and the three seasons before, as C2-14 does), replayed
      # against the league's real draft and scored by the season's actual points under its rules.
      # Hockey uses ESPN's numbers throughout, as {#review} does.
      #
      # @param game [Symbol] one of {Web::GAMES}
      # @param league_id [Integer] ESPN's league ID
      # @param season [Integer] ESPN's season ID, a past one
      # @return [BacktestReport]
      # @raise [SportsIngest::NotFound] if the league has no draft for +season+
      # @raise [SportsIngest::AuthError] if the cookies are missing or ESPN rejects them
      # @raise [ScoringRules::UnsupportedFormat] for a league that isn't scored by points
      # @raise [ValueBoard::PoolTooSmall] if ESPN's player pool is missing players
      def backtest(game, league_id, season:)
        client = @client.call(game)
        draft = SportsIngest::ESPN::Read::Drafts.new(client: client).history(league_id, season: season)
        settings = SportsIngest::ESPN::Read::LeagueSettings.new(client: client).fetch(league_id, season: season)
        rules = ScoringRules.from_settings(settings)
        start = season - START_YEAR_OFFSET.fetch(game)
        pool = @pool.call(game)
        tool = RescoreHistory.new(rules)
        board, eligibility, value_board, projected_lines, past = build_board(pool, tool, rules, settings, start, game)
        actual = season_lines(pool, start)
        points = tool.rescore(actual).to_h { [it.player_id, it.points] }
        slots = settings.fetch(:roster_slots).except(ValueBoard::BENCH, ValueBoard::INJURED_RESERVE).select { |_, n| n.positive? }
        games = actual.filter_map { |line| [line.player_id, line.stats[GAMES_PLAYED_STAT.fetch(game)].to_f] if line.stats.key?(GAMES_PLAYED_STAT.fetch(game)) }.to_h
        backtest = Backtest.new(picks: draft.picks, board: board, eligibility: eligibility, points: points,
          starting_slots: slots, flex: value_board.flex_slots, games: games, season_games: SeasonGames.for(game, start),
          position_limits: value_board.position_limits, shape: (game == :football) ? [:skill_depth] : [])
        names = (projected_lines + past.flatten + actual).to_h { [it.player_id, it.full_name] }
        BacktestReport.new(backtest, names: names, teams: settings[:teams].to_h { [it[:id], it[:name]] }, game: game)
      end

      # A league's draft snapshot for the draft of +season+ (ADR 0007): the same board the backtest uses,
      # built from ESPN's projection and the three seasons before, for a draft that hasn't happened.
      # Run it while online; the live board then works from the saved file with the network off.
      #
      # @param game [Symbol] one of {Web::GAMES}
      # @param league_id [Integer] ESPN's league ID
      # @param season [Integer] ESPN's season ID of the draft
      # @param league_name [String, nil] the league's name, kept in the snapshot for listing
      # @return [DraftSnapshot]
      # @param fresh [Boolean] read ESPN directly, past the gem's cache, so a refresh can't come back with
      #   old data (and fails if ESPN can't be reached)
      # @raise [SportsIngest::AuthError] if the cookies are missing or ESPN rejects them
      # @raise [ScoringRules::UnsupportedFormat] for a league that isn't scored by points
      # @raise [ValueBoard::PoolTooSmall] if ESPN's player pool is missing players
      def snapshot(game, league_id, season:, league_name: nil, fresh: false)
        client = (fresh ? @fresh_client : @client).call(game)
        settings = SportsIngest::ESPN::Read::LeagueSettings.new(client: client).fetch(league_id, season: season)
        rosters = SportsIngest::ESPN::Read::Rosters.new(client: client).fetch(league_id, season: season)
        rules = ScoringRules.from_settings(settings)
        pool = (fresh ? @fresh_pool : @pool).call(game)
        start = season - START_YEAR_OFFSET.fetch(game)
        board, eligibility, value_board, projected_lines, past = build_board(pool, RescoreHistory.new(rules), rules, settings, start, game)
        names = (projected_lines + past.flatten).to_h { [it.player_id, it.full_name] }
        slots = settings.fetch(:roster_slots)
        team_ids = settings[:teams].map { it[:id] }
        asked = Time.now.utc.iso8601
        order, read = begin
          found = draft_order(game, league_id, season: season, team_ids: team_ids)
          [found, (found ? :ok : :none)]
        rescue SportsIngest::Error
          [nil, :failed] # an optional extra read: without it the board says it is using the team list
        end
        DraftSnapshot.new(game: game, season: season, league_id: league_id, league_name: league_name,
          draft_order: order&.team_ids, order_source: (order ? :espn : :team_list), order_at: (asked if order),
          espn_order: order&.team_ids, order_read: read, order_read_at: asked,
          teams: settings[:teams].map { {id: it[:id], name: it[:name]} },
          my_team_id: DraftReview.my_team_id(rosters, @swid.call), bench: slots.fetch(ValueBoard::BENCH, 0),
          starting_slots: value_board.starting_slots, flex: value_board.flex_slots,
          players: board.map do |row|
            DraftSnapshot::Player.new(player_id: row.player_id, name: names.fetch(row.player_id, "ESPN player ##{row.player_id}"),
              slots: Array(eligibility[row.player_id]), projected_points: row.projected_points.to_f, value: row.value.to_f)
          end)
      end

      # ESPN's round-one draft order for a league, read past the gem's cache.
      #
      # @param game [Symbol]
      # @param league_id [Integer]
      # @param season [Integer]
      # @param team_ids [Array<Integer>] the league's teams
      # @return [DraftOrder::Result, nil] +nil+ when ESPN has no usable order (the board then uses the
      #   team list's order and says so)
      # @raise [SportsIngest::Error] if ESPN can't be read (a timeout, rejected cookies)
      def draft_order(game, league_id, season:, team_ids:)
        DraftOrder.read(@fresh_client.call(game), league_id, season: season, team_ids: team_ids)
      rescue SportsIngest::NotFound
        nil # ESPN has no settings to read for it
      end

      # @return [Boolean] false: this source reads the user's own leagues
      def demo?
        false
      end

      private

      # The board for the draft of the season starting +start+, from ESPN's projection and the three
      # seasons before it.
      def build_board(pool, tool, rules, settings, start, game)
        projected_lines = pool.projected_stats(seasons: [start])
        past = ((start - ProjectionBlend::DEFAULT_WEIGHTS.keys.grep(Integer).max)...start).map { season_lines(pool, it) }
        history = tool.rescore(past.flatten)
        blended = ProjectionBlend.new(rules).blend(projected: tool.rescore(projected_lines), history: history,
          season: start)
        eligibility = ValueBoard.eligibility(projected_lines, *past.reverse)
        hockey = game == :hockey
        value_board = ValueBoard.new(settings, calibration: (ValueBoard::CALIBRATION if hockey),
          **(hockey ? @board_options : {}))
        board = value_board.build(blended, eligibility: eligibility, history: history,
          seen: (seen_players(past, game) if hockey)).rows
        [board, eligibility, value_board, projected_lines, past]
      end

      # IDs of players who played (at least one game) in the seasons the availability option looks at: the
      # season before by default, or any of the past seasons with +seen_in: :history+. Empty if the season
      # could not be read, and the option then does nothing.
      def seen_players(past, game)
        stat = GAMES_PLAYED_STAT.fetch(game)
        scope = @board_options.dig(:availability, :seen_in)
        lines = (scope == :history) ? past.flatten : Array(past.last)
        lines.select { it.stats[stat].to_f.positive? }.to_set(&:player_id)
      end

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
          position = SportsIngest::ESPN::Read::Positions.name_for(game, line.default_position_id) if line.default_position_id
          [line.player_id, {name: line.full_name, position: position}]
        end
      end
    end
  end
end
