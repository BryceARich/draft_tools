# frozen_string_literal: true

module DraftTools
  # Tier information for the live board, as a read-only view over a {LiveDraft} (ADR 0072). At each position it
  # groups the players left into tiers, where a tier ends at a big drop in value, and works out the cost of
  # waiting from the user's team's next turn. It is information for a person to read, not a pick rule: the
  # backtest found tiers a worse automatic pick in hockey (ADR 0026), so nothing here chooses a player.
  #
  # A tier ends where the gap to the next player is at least {GAP_FACTOR} times the median gap among the
  # position's top {TOP} players. A flex player is looked up under the position he is listed under, so he
  # takes that position's shading.
  #
  # @example
  #   view = DraftTools::TierView.new(draft, team_id: my_team_id)
  #   view.for("C", player_id)&.then { [it.tier, it.edge] } # => [1, true]
  class TierView
    # A tier break needs a gap at least this many times the median gap of the position's top players.
    # A placeholder: the backtest never tuned a tier cut (ADR 0026).
    GAP_FACTOR = 2.0

    # How many of a position's best players the median gap is taken over.
    TOP = 12

    # Where one player stands.
    #
    # @!attribute [r] tier
    #   @return [Integer] 1 for the best tier at the position
    # @!attribute [r] edge
    #   @return [Boolean] whether he is the last before a drop-off
    # @!attribute [r] drop
    #   @return [Float, nil] the value lost to the next tier, on an edge
    Standing = Struct.new(:tier, :edge, :drop, keyword_init: true)

    # What waiting costs at one position, from the team's next turn.
    #
    # @!attribute [r] position
    #   @return [String]
    # @!attribute [r] best
    #   @return [Float] the best value left at the position
    # @!attribute [r] expected
    #   @return [Float] the value expected to be left at the team's next turn
    # @!attribute [r] cost
    #   @return [Float] +best - expected+
    # @!attribute [r] picks
    #   @return [Integer] the picks the room makes before that turn
    Waiting = Struct.new(:position, :best, :expected, :cost, :picks, keyword_init: true)

    # @return [Hash{String => Waiting}] per position, empty without a team or a later turn
    attr_reader :waiting

    # @param draft [LiveDraft]
    # @param team_id [Integer, nil] the user's team; without it there is no cost of waiting, only tiers
    def initialize(draft, team_id: nil)
      @draft = draft
      @positions = draft.snapshot.starting_slots.keys - draft.snapshot.flex.keys
      @lists = @positions.to_h do |position|
        [position, draft.available.select { it.slots.include?(position) }.sort_by { -it.value }]
      end
      @standings = @lists.to_h { |position, players| [position, standings(players)] }
      @waiting = team_id ? waiting_by_position(team_id) : {}
    end

    # @param position [String]
    # @param player_id [Integer]
    # @return [Standing, nil] +nil+ for a position with no starting slot, or a player already gone
    def for(position, player_id)
      @standings.dig(position, player_id)
    end

    # The position a player is shown under in a single list: his first position with a starting slot.
    #
    # @param player [DraftSnapshot::Player]
    # @return [String, nil]
    def position_of(player)
      (player.slots & @positions).first
    end

    private

    def standings(players)
      values = players.map(&:value)
      gaps = values.each_cons(2).map { |a, b| a - b }
      limit = threshold(gaps.first(TOP))
      tier = 1
      players.each_with_index.to_h do |player, i|
        gap = gaps[i]
        edge = !gap.nil? && limit && gap >= limit && gap.positive?
        standing = Standing.new(tier: tier, edge: edge ? true : false, drop: (gap if edge))
        tier += 1 if edge
        [player.player_id, standing]
      end
    end

    # The smallest gap that counts as a tier break, or +nil+ when the position has no gaps worth breaking on.
    def threshold(gaps)
      return if gaps.empty?

      median = gaps.sort[gaps.size / 2]
      reference = median.positive? ? median : (gaps.select(&:positive?).sum / [gaps.count(&:positive?), 1].max)
      reference.positive? ? GAP_FACTOR * reference : nil
    end

    def waiting_by_position(team_id)
      steps = picks_before_turn(team_id)
      return {} unless steps

      share = CostOfWaiting.takes_share(recent: recent_positions, taken: taken_positions,
        slots: @draft.snapshot.starting_slots, flex: @draft.snapshot.flex, teams: @draft.snapshot.teams.size)
      @lists.each_with_object({}) do |(position, players), out|
        values = players.map(&:value)
        next if values.empty?

        takes = steps * share.fetch(position, 0.0)
        expected = CostOfWaiting.interpolate(values, takes)
        out[position] = Waiting.new(position: position, best: values.first, expected: expected,
          cost: values.first - expected, picks: steps)
      end
    end

    # Picks the room makes before the team's next turn: the ones until its turn, or when it is on the
    # clock, those between this pick and the one after. +nil+ when the team has no turn left.
    def picks_before_turn(team_id)
      now = @draft.picks.size
      turns = (now...@draft.total_picks).select { |i| @draft.team_for_pick(i) == team_id }
      return if turns.empty?

      (turns.first == now) ? (turns[1] && (turns[1] - now - 1)) : (turns.first - now)
    end

    def recent_positions
      @draft.picks.last(@draft.snapshot.teams.size).map { position_key(@draft.player(it.player_id)) }
    end

    def taken_positions
      available = @draft.available.to_h { [it.player_id, true] }
      @draft.snapshot.players.reject { available[it.player_id] }.map { position_key(it) }
    end

    def position_key(player)
      player&.slots&.first
    end
  end
end
