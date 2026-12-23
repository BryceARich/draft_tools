# frozen_string_literal: true

module DraftTools
  # The arithmetic behind "the cost of waiting" at a position (ADR 0026), shared by the {Backtest}'s
  # +:tiers+ ranking and the live board's {TierView} so the two cannot drift apart: how many players of a
  # position the room is expected to take before a team's next turn, and what the best player at the
  # position is worth beside the one expected to be left.
  module CostOfWaiting
    # How much of a position's recent share of picks, against its share of open roster demand, counts in the
    # expected takes. A placeholder the backtest tunes.
    RECENT_WEIGHT = 0.5

    # Each position's expected share of the next picks: its share of the last +teams+ picks blended with its
    # share of the starting-slot demand still open league-wide (a flex slot's demand split among the
    # positions it takes).
    #
    # @param recent [Array<String, nil>] the position of each of the last +teams+ picks
    # @param taken [Array<String, nil>] the position of every player already gone, keepers included
    # @param slots [Hash{String => Integer}] starting slots per team
    # @param flex [Hash{String => Array<String>}] flex slot => the positions it takes
    # @param teams [Integer] teams in the league
    # @return [Hash{String => Float}] position => share, summing to about 1
    def self.takes_share(recent:, taken:, slots:, flex:, teams:)
      recent = recent.tally
      taken_by = taken.tally
      demand = Hash.new(0.0)
      slots.each do |slot, count|
        members = flex.fetch(slot, [slot])
        members.each { demand[it] += teams * count.to_f / members.size }
      end
      demand.each_key { demand[it] = [demand[it] - taken_by.fetch(it, 0), 0.0].max }
      recent_total = recent.values.sum.to_f
      demand_total = demand.values.sum
      (demand.keys | recent.keys).to_h do |position|
        r = recent_total.zero? ? 0.0 : recent.fetch(position, 0) / recent_total
        d = demand_total.zero? ? 0.0 : demand[position] / demand_total
        [position, RECENT_WEIGHT * r + (1 - RECENT_WEIGHT) * d]
      end
    end

    # The value at fractional index +steps+ (0 is the best) in a best-first list; the last value past the end.
    #
    # @param values [Array<Float>] best first
    # @param steps [Float] how far down the list, may be fractional
    # @return [Float]
    def self.interpolate(values, steps)
      low = steps.floor
      return values.last if low >= values.size - 1

      values[low] + (values[low + 1] - values[low]) * (steps - low)
    end

    # What waiting costs at a position: the best value, less the value expected to be left.
    #
    # @param values [Array<Float>] the position's values, best first
    # @param expected_takes [Float] players of the position expected to go before the next turn
    # @return [Float]
    def self.cost(values, expected_takes)
      values.first - interpolate(values, expected_takes)
    end
  end
end
