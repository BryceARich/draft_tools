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

      # @return [Backtest] the replay this report is about, for callers that run their own strategies
      attr_reader :backtest

      # @param backtest [Backtest]
      # @param names [Hash{Integer => String}] ESPN player ID => name
      # @param teams [Hash{Integer => String}] team ID => name
      # @param game [Symbol] +:hockey+ or +:football+; the best lineup is shown for football only (ADR 0051)
      def initialize(backtest, names:, teams:, game: :hockey)
        @game = game
        @backtest = backtest
        @names = names
        @teams = teams
      end

      # @return [Hash] {Backtest#league_summary} for {STRATEGIES}, one team at a time, other teams as drafted
      def summary
        @summary ||= @backtest.league_summary(STRATEGIES.keys)
      end

      # @return [Hash] {Backtest#league_summary} for the real picks and our board with every other team using
      #   our board, so both strategies are scored in the same room (ADR 0051)
      def same_room_summary
        @same_room_summary ||= @backtest.league_summary(%i[real ours], opponents: :ours)
      end

      # Football lineups are set weekly, so players collide for the same slots and the best lineup is the
      # measure that matters. Hockey lineups are set nightly and nearly every rostered player who plays can
      # start, so the pick total is the measure there and the lineup is left off the page (ADR 0051).
      #
      # @return [Boolean] whether the page shows the best lineup beside the pick total
      def lineup?
        @game == :football
      end

      # @return [Hash] as {#summary}, scoring each team's best lineup ({Backtest#lineup_total}) instead
      #   of its pick total, so a bench player counts only as much as he would have played
      def lineup_summary
        @lineup_summary ||= @backtest.league_summary(STRATEGIES.keys, lineup: true)
      end

      # @return [Hash] as {#same_room_summary}, scoring each team's best lineup
      def same_room_lineup_summary
        @same_room_lineup_summary ||= @backtest.league_summary(%i[real ours], opponents: :ours, lineup: true)
      end

      # @return [Hash] as {#summary}, leaving out players who missed time (under 80% of a full season)
      def healthy_summary
        @healthy_summary ||= @backtest.league_summary(STRATEGIES.keys, healthy: true)
      end

      # @return [Hash{Symbol => Float}] league total when every team uses the strategy ({Backtest#everyone}), scored by {#beaten_measure}
      def everyone
        @everyone ||= %i[ours best_overall highest_drafted].to_h { [it, @backtest.everyone(it, lineup: lineup?)[:league]] }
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

      # Every team's real picks against our board playing that team, in the same room for both (every other
      # team drafting by our board) and in the real room, by draft position. The maintainer's team is the
      # hardest case for the board, not the typical one (ADR 0051).
      #
      # @return [Array<Hash>] per team, in draft order: +:team_id+, +:position+, +:real+ and +:ours+ in the real
      #   room, +:same_real+ and +:same_ours+ in the same room
      def team_rows
        @team_rows ||= @backtest.draft_positions.sort_by(&:last).map do |id, position|
          {team_id: id, position: position,
           real: real_room[:by_team].fetch(:real).fetch(id), ours: real_room[:by_team].fetch(:ours).fetch(id),
           same_real: same_room[:by_team].fetch(:real).fetch(id), same_ours: same_room[:by_team].fetch(:ours).fetch(id)}
        end
      end

      # How many teams our board beats in a room, on the measure the game is judged by: the pick total for
      # hockey, the best lineup for football, where the board no longer takes bench QBs and so gives up
      # pick total by design (ADR 0101).
      #
      # @param room [Symbol] +:real+ or +:same+
      # @return [Integer]
      def teams_beaten(room)
        by_team = ((room == :same) ? same_room : real_room)[:by_team]
        @backtest.team_ids.count { by_team.fetch(:ours).fetch(it).round(1) > by_team.fetch(:real).fetch(it).round(1) }
      end

      # The real-room summary on the measure the page judges by ({#beaten_measure}).
      #
      # @return [Hash]
      def real_room
        lineup? ? lineup_summary : summary
      end

      # The same-room summary on the measure the page judges by ({#beaten_measure}).
      #
      # @return [Hash]
      def same_room
        lineup? ? same_room_lineup_summary : same_room_summary
      end

      # @return [String] what {#teams_beaten} counts
      def beaten_measure
        lineup? ? "best lineup" : "pick total"
      end

      # @param id [Integer] team ID
      # @return [String]
      def team(id)
        @teams.fetch(id) { "Team #{id}" }
      end
    end
  end
end
