#!/usr/bin/env ruby
# frozen_string_literal: true

# ADR 0051's "is the late gap the price of our early lead?" test (hockey, your own leagues, ESPN cookies
# needed). For each team-season it replays the draft with one team on the real picks, on our board, or on
# the real picks to round 5 or 10 and our board after, and writes the points by round (and the picks under
# 20 points) to OUT/cum_<room>.json. Nothing league-specific is printed.
#
#   OUT=~/draft_tools_out ROOM=real script/late_gap_matched.rb   # the other teams draft as they did
#   OUT=~/draft_tools_out ROOM=same script/late_gap_matched.rb   # the other teams draft by our board
#
# OUT must be an existing folder outside any git repository (the output names teams by ID). It stops
# with an error, rather than skipping, if a season fails for any reason but ESPN having no draft for it,
# and writes nothing if no season ran.

require "bundler/setup"
require "json"
require_relative "../lib/draft_tools/web"
require_relative "lib/late_gap_options"

begin
  options = RepoTools::LateGapOptions.from_env(ENV)
rescue RepoTools::LateGapOptions::Error => e
  abort "late_gap_matched: #{e.message}"
end

# +:hybrid+ takes the real picks through round +cut+ and our board after. It reaches into Backtest's
# private pick-choosing (+strategy_for+ and +choose+), which has no public hook for this.
class HybridBacktest < DraftTools::Backtest
  attr_accessor :cut

  def choose(strategy, pick, taken, rosters)
    return super(pick.round <= cut ? :real : :ours, pick, taken, rosters) if strategy == :hybrid

    super
  end
end

SHAPE = %i[goalies_first no_depth_defense].freeze
ids = DraftTools::Web::LeagueSource.new.leagues(:hockey, season: 2027).map { it[:league_id] }
reviews = DraftTools::Web::ReviewSource.new
out = []
ids.each_with_index do |lid, li|
  (2022..2026).each do |season|
    begin
      report = reviews.backtest(:hockey, lid, season: season)
    rescue SportsIngest::NotFound
      next # the league has no draft that season
    end
    bt = HybridBacktest.new(**report.backtest.options, shape: SHAPE)
    n = bt.team_ids.size
    round = ->(choice) { (choice.overall_pick - 1) / n + 1 }
    record = lambda do |who, team, choices|
      picks = choices.reject(&:keeper)
      {who: who, season: season, t: team, rounds: picks.group_by(&round).transform_values { |l| l.sum(&:points) },
       low: picks.select { it.points < 20 }.group_by(&round).transform_values(&:size)}
    end
    bt.team_ids.each do |t|
      others = bt.team_ids.to_h { [it, (options.room == "same") ? :ours : :real] }
      out << record.("real", t, bt.run(others.merge(t => :real))[t])
      out << record.("ours", t, bt.run(others.merge(t => :ours))[t])
      [5, 10].each do |k|
        bt.cut = k
        out << record.("hybrid#{k}", t, bt.run(others.merge(t => :hybrid))[t])
      end
    end
    warn "done #{li} #{season}"
  end
end
abort "late_gap_matched: no season could be replayed; nothing written" if out.empty?

File.write(options.path, JSON.dump(out))
warn "wrote #{options.path}"
