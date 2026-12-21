# frozen_string_literal: true

module DraftTools
  # Regular-season games per team, by sport and season, for reading games played against a season's
  # length (missed-time flags, goalie roles).
  #
  # A table for now: the NHL's numbers are from its stats API's season list (+numberOfGames+),
  # except 2019-20, where teams played about 70 of 82 before the pause. +sports_ingest#141+ asks the
  # library to provide them; when it does, read them from there.
  #
  # @example
  #   DraftTools::SeasonGames.for(:hockey, 2026) # => 84 (2026-27)
  #   DraftTools::SeasonGames.for(:football, 2020) # => 16
  module SeasonGames
    # NHL seasons that weren't the usual length, by start year.
    HOCKEY = {2012 => 48, 2019 => 70, 2020 => 56}.freeze

    # The first NHL season of 84 games, by start year (2026-27).
    HOCKEY_84_FROM = 2026

    # The first NFL season of 17 games.
    FOOTBALL_17_FROM = 2021

    # The length the games thresholds are written for: hockey 82, football 17.
    REFERENCE = {hockey: 82, football: 17}.freeze

    module_function

    # @param game [Symbol] +:hockey+ or +:football+
    # @param season [Integer] start year (2026 is 2026-27 hockey, the 2026 football season)
    # @return [Integer] regular-season games per team
    # @raise [ArgumentError] for an unknown game
    def for(game, season)
      case game
      when :hockey then HOCKEY.fetch(season) { (season >= HOCKEY_84_FROM) ? 84 : 82 }
      when :football then (season >= FOOTBALL_17_FROM) ? 17 : 16
      else raise ArgumentError, "unknown game #{game.inspect}"
      end
    end
  end
end
