# frozen_string_literal: true

require_relative "../../lib/draft_tools/web"

module RepoTools
  # A {DraftTools::Backtest} with one more strategy, +:hybrid+: the real picks through round +cut+, then our
  # board (+:ours+). For +script/late_gap_matched.rb+ (ADR 0051).
  #
  # {DraftTools::Backtest} has no public hook for a strategy of its own, so this overrides two private
  # methods: +strategy_for+, which would otherwise refuse +:hybrid+ as unknown, and +choose+.
  class HybridBacktest < DraftTools::Backtest
    # @return [Integer] the last round that takes the real pick
    attr_accessor :cut

    private

    def strategy_for(strategies, team_id)
      strategy = strategies.is_a?(Symbol) ? strategies : strategies.fetch(team_id, :real)
      (strategy == :hybrid) ? strategy : super
    end

    def choose(strategy, pick, taken, rosters)
      return super((pick.round <= cut) ? :real : :ours, pick, taken, rosters) if strategy == :hybrid

      super
    end
  end
end
