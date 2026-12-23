# frozen_string_literal: true

module DraftTools
  # The order teams pick in round one, as ESPN keeps it in a league's draft settings
  # (+settings.draftSettings.pickOrder+, a list of team IDs). Later rounds snake from it, and the
  # live board's "on the clock" follows it (ADR 0079). ESPN may only fix the order shortly before the
  # draft, so before then it can be the team list's own order or an earlier draw; read it again later.
  #
  # @example
  #   DraftTools::DraftOrder.from_payload(payload, team_ids: [1, 2, 3])&.team_ids # => [2, 3, 1]
  class DraftOrder
    # @!attribute [r] team_ids
    #   @return [Array<Integer>] round one, first pick first
    # @!attribute [r] order_type
    #   @return [String, nil] how ESPN says the order is set (for example +"RANDOM"+ or +"MANUAL"+)
    # @!attribute [r] draft_date
    #   @return [Integer, nil] when ESPN says the draft starts, in milliseconds since the epoch
    Result = Struct.new(:team_ids, :order_type, :draft_date, keyword_init: true)

    # The view that carries the draft settings in a league payload.
    VIEW = "mSettings"

    # Reads a league's draft order.
    #
    # @param client [#league] an ESPN reader (+SportsIngest::ESPN::Read::Client+)
    # @param league_id [Integer]
    # @param season [Integer] ESPN's season ID
    # @param team_ids [Array<Integer>] the league's teams, to check the order against
    # @return [Result, nil] +nil+ when ESPN carries no usable order
    # @raise [SportsIngest::Error] reading ESPN
    def self.read(client, league_id, season:, team_ids:)
      from_payload(client.league(league_id, season: season, views: [VIEW]), team_ids: team_ids)
    end

    # @param payload [Hash] a league payload with +mSettings+
    # @param team_ids [Array<Integer>] the league's teams
    # @return [Result, nil] +nil+ unless the order lists every team exactly once
    def self.from_payload(payload, team_ids:)
      settings = payload.is_a?(Hash) ? payload.dig("settings", "draftSettings") : nil
      order = settings.is_a?(Hash) ? settings["pickOrder"] : nil
      return unless order.is_a?(Array) && order.all?(Integer) && order.sort == team_ids.sort

      Result.new(team_ids: order, order_type: settings["orderType"], draft_date: settings["date"])
    end
  end
end
