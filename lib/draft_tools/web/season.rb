# frozen_string_literal: true

require "date"

module DraftTools
  module Web
    # Which ESPN season is "current" for a game on a given day.
    #
    # ESPN names a hockey season by the year it ends (2026-27 is +2027+) and a football season by the
    # year it starts. Hockey rolls over to the next season in July, after the Stanley Cup and before
    # drafts; football rolls over in March, after the Super Bowl.
    module Season
      # The month each game's next season becomes the current one.
      ROLLOVER_MONTH = {hockey: 7, football: 3}.freeze

      # The earliest season the season picker offers: ESPN keeps league history from 2018. A season a league
      # wasn't in shows as having no draft.
      FIRST_SEASON = 2018

      # @param game [Symbol] +:hockey+ or +:football+
      # @param today [Date] the day to answer for
      # @return [Integer] ESPN's season ID for +game+ on +today+
      # @raise [KeyError] if +game+ isn't one of {ROLLOVER_MONTH}
      # @example
      #   DraftTools::Web::Season.current(:hockey, Date.new(2026, 12, 20))   # => 2027
      #   DraftTools::Web::Season.current(:football, Date.new(2026, 12, 20)) # => 2026
      def self.current(game, today = Date.today)
        rolled = today.month >= ROLLOVER_MONTH.fetch(game)
        case game
        when :hockey then rolled ? today.year + 1 : today.year
        else rolled ? today.year : today.year - 1
        end
      end
    end
  end
end
