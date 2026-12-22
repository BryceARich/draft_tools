# frozen_string_literal: true

require_relative "../draft_tools"

module DraftTools
  # The local web app: a server-rendered Roda page on 127.0.0.1 that lists the ESPN leagues for
  # whoever's cookies are set and switches between them (ADR 0020 in +docs/adr/0020-roda-app-shell.md+).
  # +bin/server+ starts it; +bin/server --demo+ serves invented leagues instead.
  module Web
    # The games the app lists, in the order the page shows them.
    GAMES = %i[hockey football].freeze

    require_relative "web/season"
    require_relative "web/league_source"
    require_relative "web/demo_league_source"
    require_relative "web/snapshot_store"
    require_relative "web/draft_sessions"
    require_relative "web/backtest_report"
    require_relative "web/review_source"
    require_relative "web/demo_review_source"
    require_relative "web/app"
  end
end
