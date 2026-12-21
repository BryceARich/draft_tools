# frozen_string_literal: true

module DraftTools
  module Web
    # What the backtest page shows: the replay's league summary, the all-teams run and the real draft
    # pick by pick with the best players still there (ADR 0024). It runs {Backtest} on plain data, so
    # {DemoReviewSource} and a future ESPN-backed source build it the same way.
    #
    # @example
    #   report = DraftTools::Web::BacktestReport.new(backtest, names: {1 => "A Skater"}, teams: {1 => "Ice Pals"})
    #   report.summary[:totals][:ours] # => 9602.1
    class BacktestReport
      # Strategies compared in the summary, in the order shown, with their labels.
      STRATEGIES = {
        real: "Actual picks",
        ours: "Our board, for slots still needed",
        best_overall: "Best overall by blended points",
        highest_drafted: "Earliest drafted in the real draft"
      }.freeze

      # How the other teams draft in run 2, with their labels (ADR 0024). The room that follows ESPN's
      # projection is the same as best overall (ADR 0024, "ESPN's recommendation is folded into ours").
      OPPONENT_MODES = {
        ours: "Every other team uses our board",
        best_overall: "Every other team takes the best overall by blended points",
        highest_drafted: "Every other team takes the earliest drafted"
      }.freeze

      # What the team being replayed tries in run 2.
      OPPONENT_STRATEGIES = %i[real ours].freeze

      # @param backtest [Backtest]
      # @param names [Hash{Integer => String}] ESPN player ID => name
      # @param teams [Hash{Integer => String}] team ID => name
      def initialize(backtest, names:, teams:)
        @backtest = backtest
        @names = names
        @teams = teams
      end

      # @return [Hash] {Backtest#league_summary} for {STRATEGIES}, one team at a time, other teams as drafted
      def summary
        @summary ||= @backtest.league_summary(STRATEGIES.keys)
      end

      # @return [Hash] as {#summary}, leaving out players who missed time (under 80% of a full season)
      def healthy_summary
        @healthy_summary ||= @backtest.league_summary(STRATEGIES.keys, healthy: true)
      end

      # @return [Hash{Symbol => Hash}] {Backtest#everyone} for each strategy in {STRATEGIES} but the real
      #   picks: +:league+ (the total), +:totals+ by team and +:by_position+ by draft position
      def everyone_detail
        @everyone_detail ||= %i[ours best_overall highest_drafted].to_h { [it, @backtest.everyone(it)] }
      end

      # @return [Hash{Symbol => Float}] league total when every team uses the strategy ({Backtest#everyone})
      def everyone
        everyone_detail.transform_values { it[:league] }
      end

      # @return [Hash{Symbol => Hash}] run 2: for each of {OPPONENT_MODES}, {Backtest#league_summary} of
      #   {OPPONENT_STRATEGIES}, one team at a time
      def opponents
        @opponents ||= @backtest.against_opponents(OPPONENT_STRATEGIES, OPPONENT_MODES.keys)
      end

      # @return [Array<Backtest::PickView>] the real picks
      def views
        @views ||= @backtest.pick_views
      end

      # @param id [Integer] ESPN player ID
      # @return [String]
      def name(id)
        @names.fetch(id) { "ESPN player ##{id}" }
      end

      # @param id [Integer] team ID
      # @return [String]
      def team(id)
        @teams.fetch(id) { "Team #{id}" }
      end
    end
  end
end
