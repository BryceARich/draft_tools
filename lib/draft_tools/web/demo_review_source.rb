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

      # The first ESPN season the demo leagues played (2024-25 hockey).
      FIRST_SEASON = 2025

      # Starting slots for the invented league's backtest.
      BACKTEST_SLOTS = {"C" => 1, "LW" => 1, "RW" => 1, "D" => 1, "G" => 1}.freeze

      # A board row in the shape {Backtest} reads: the demo has no full {ValueBoard}.
      BoardLine = Struct.new(:player_id, :projected_points, :value, keyword_init: true)

      # @param path [String] a JSON file with +my_team_id+, +teams+, +picks+ and +players+
      # @raise [Errno::ENOENT] if +path+ doesn't exist
      # @raise [JSON::ParserError] if it isn't JSON
      def initialize(path: FIXTURE)
        @data = JSON.parse(File.read(path), symbolize_names: true)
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
        DraftReview.new(draft: draft, teams: @data[:teams], seasons: seasons(share), players: players,
          my_team_id: @data[:my_team_id], in_progress: current, goalie_roles: goalie_roles)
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
        players = @data[:players]
        floor = players.group_by { it[:position] }.transform_values { |list| list.map { it[:projected] }.min }
        board = players.map do |player|
          BoardLine.new(player_id: player[:player_id], projected_points: player[:projected].to_f,
            value: (player[:projected] - floor.fetch(player[:position])).to_f)
        end
        picks = draft.picks
        backtest = Backtest.new(picks: picks, board: board, eligibility: players.to_h { [it[:player_id], [it[:position]]] },
          points: players.to_h { [it[:player_id], it[:points]] }, starting_slots: BACKTEST_SLOTS, flex: {})
        BacktestReport.new(backtest, names: players.to_h { [it[:player_id], it[:name]] },
          teams: @data[:teams].to_h { [it[:id], it[:name]] })
      end

      # @return [Boolean] true: this draft is invented
      def demo?
        true
      end

      private

      def draft
        picks = @data[:picks].map do |pick|
          SportsIngest::ESPN::Read::DraftPick.new(**pick.slice(:overall_pick, :round, :round_pick, :team_id,
            :player_id, :keeper))
        end
        SportsIngest::ESPN::Read::Draft.new(season: nil, drafted: true, in_progress: false, picks: picks)
      end

      def seasons(share)
        @data[:players].map do |player|
          games = (player[:games_played] * share).round
          RescoreHistory::Season.new(player_id: player[:player_id], full_name: player[:name], season: nil,
            points: (player[:points] * share).to_f.round(1), by_stat: {}, source: :espn, games_played: games,
            points_per_game: nil)
        end
      end

      def players
        @data[:players].to_h { |player| [player[:player_id], {name: player[:name], position: player[:position]}] }
      end

      def goalie_roles
        @data[:players].select { |player| player[:goalie_role] }.to_h do |player|
          [player[:player_id], {role: player[:goalie_role].to_sym, dropped: player[:role_dropped] == true,
            rose: player[:role_rose] == true}]
        end
      end
    end
  end
end
