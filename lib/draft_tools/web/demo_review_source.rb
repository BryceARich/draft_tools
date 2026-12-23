# frozen_string_literal: true

require "json"

module DraftTools
  module Web
    # An invented draft for +bin/server --demo+ (ADR 0022), read from a fixture in the repo. Every demo
    # hockey league shows the same draft. The demo leagues start in {FIRST_SEASON}, so the page's
    # "no history" state can be clicked through; the current season shows a third of each number, as a
    # season in progress would. It needs no cookies and never touches the network.
    class DemoReviewSource
      # The invented draft shipped with the app.
      FIXTURE = File.expand_path("demo/draft_review.json", __dir__)

      # The invented football draft (ADR 0025).
      FOOTBALL_FIXTURE = File.expand_path("demo/draft_review_football.json", __dir__)

      # The first ESPN season the demo leagues played (2024-25 hockey).
      FIRST_SEASON = 2025

      # Starting slots for the invented league's backtest.
      BACKTEST_SLOTS = {"C" => 1, "LW" => 1, "RW" => 1, "D" => 1, "G" => 1}.freeze

      # Starting slots for the invented football league's backtest.
      FOOTBALL_BACKTEST_SLOTS = {"QB" => 1, "RB" => 2, "WR" => 2, "TE" => 1, "K" => 1, "D/ST" => 1}.freeze

      # A board row in the shape {Backtest} reads: the demo has no full {ValueBoard}.
      BoardLine = Struct.new(:player_id, :projected_points, :value, keyword_init: true)

      # @param path [String] a JSON file with +my_team_id+, +teams+, +picks+ and +players+ for hockey
      # @param football_path [String] the same for football
      # @raise [Errno::ENOENT] if a path doesn't exist
      # @raise [JSON::ParserError] if it isn't JSON
      def initialize(path: FIXTURE, football_path: FOOTBALL_FIXTURE)
        @fixtures = {hockey: JSON.parse(File.read(path), symbolize_names: true),
                     football: JSON.parse(File.read(football_path), symbolize_names: true)}
      end

      # The invented draft review; +league_id+ is ignored.
      #
      # @param game [Symbol] one of {Web::GAMES}
      # @param league_id [Integer] ESPN's league ID (unused)
      # @param season [Integer] ESPN's season ID
      # @param current [Boolean] whether +season+ is the one being played now
      # @return [DraftReview]
      # @raise [SportsIngest::NotFound] for a season before {FIRST_SEASON}
      # @example
      #   DraftTools::Web::DemoReviewSource.new.review(:hockey, 1001, season: 2026, current: false)
      def review(game, league_id, season:, current:)
        if season < FIRST_SEASON
          raise SportsIngest::NotFound.new("demo league #{league_id} has no season #{season}", source: :espn)
        end

        share = current ? 1 / 3r : 1
        data = @fixtures.fetch(game)
        DraftReview.new(draft: draft(data), teams: data[:teams], seasons: seasons(data, share),
          players: players(data), my_team_id: data[:my_team_id], in_progress: current,
          goalie_roles: goalie_roles(data),
          missed_games: DraftReview.missed_games_for(game, season - ((game == :hockey) ? 1 : 0)))
      end

      # The invented draft's backtest: a board valued from each player's invented preseason projection
      # against the lowest at his position, replayed against the draft's real points.
      #
      # @param game [Symbol] one of {Web::GAMES}
      # @param league_id [Integer] ESPN's league ID (unused)
      # @param season [Integer] ESPN's season ID
      # @return [BacktestReport]
      # @raise [SportsIngest::NotFound] for a season before {FIRST_SEASON}
      def backtest(game, league_id, season:)
        review(game, league_id, season: season, current: false) # the same not-found rule
        data = @fixtures.fetch(game)
        players = data[:players]
        floor = players.group_by { it[:position] }.transform_values { |list| list.map { it[:projected] }.min }
        board = players.map do |player|
          BoardLine.new(player_id: player[:player_id], projected_points: player[:projected].to_f,
            value: (player[:projected] - floor.fetch(player[:position])).to_f)
        end
        picks = draft(data).picks
        backtest = Backtest.new(picks: picks, board: board, eligibility: players.to_h { [it[:player_id], [it[:position]]] },
          points: players.to_h { [it[:player_id], it[:points]] }, starting_slots: (game == :football) ? FOOTBALL_BACKTEST_SLOTS : BACKTEST_SLOTS, flex: {},
          shape: (game == :football) ? [:skill_depth] : [])
        BacktestReport.new(backtest, names: players.to_h { [it[:player_id], it[:name]] },
          teams: data[:teams].to_h { [it[:id], it[:name]] }, game: game)
      end

      # The invented league's snapshot, so the live draft board runs in demo mode: the same players,
      # valued from their invented projections against the lowest at the position, ten teams.
      #
      # @param game [Symbol]
      # @param league_id [Integer]
      # @param season [Integer]
      # @param league_name [String, nil]
      # @return [DraftSnapshot]
      def snapshot(game, league_id, season:, league_name: nil)
        data = @fixtures.fetch(game)
        players = data[:players]
        floor = players.group_by { it[:position] }.transform_values { |list| list.map { it[:projected] }.min }
        DraftSnapshot.new(game: game, season: season, league_id: league_id, league_name: league_name,
          teams: data[:teams].map { {id: it[:id], name: it[:name]} }, my_team_id: data[:my_team_id],
          starting_slots: (game == :football) ? FOOTBALL_BACKTEST_SLOTS : BACKTEST_SLOTS, bench: 2, flex: {},
          players: players.map do |player|
            DraftSnapshot::Player.new(player_id: player[:player_id], name: player[:name], slots: [player[:position]],
              projected_points: player[:projected].to_f, value: (player[:projected] - floor.fetch(player[:position])).to_f)
          end)
      end

      # @return [Boolean] true: this draft is invented
      def demo?
        true
      end

      private

      def draft(data)
        picks = data[:picks].map do |pick|
          SportsIngest::ESPN::Read::DraftPick.new(**pick.slice(:overall_pick, :round, :round_pick, :team_id,
            :player_id, :keeper))
        end
        SportsIngest::ESPN::Read::Draft.new(season: nil, drafted: true, in_progress: false, picks: picks)
      end

      def seasons(data, share)
        data[:players].map do |player|
          games = (player[:games_played] * share).round
          RescoreHistory::Season.new(player_id: player[:player_id], full_name: player[:name], season: nil,
            points: (player[:points] * share).to_f.round(1), by_stat: {}, source: :espn, games_played: games,
            points_per_game: nil)
        end
      end

      def players(data)
        data[:players].to_h { |player| [player[:player_id], {name: player[:name], position: player[:position]}] }
      end

      def goalie_roles(data)
        data[:players].select { |player| player[:goalie_role] }.to_h do |player|
          [player[:player_id], {role: player[:goalie_role].to_sym, dropped: player[:role_dropped] == true,
            rose: player[:role_rose] == true}]
        end
      end
    end
  end
end
