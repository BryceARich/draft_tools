#!/usr/bin/env ruby
# frozen_string_literal: true

# ADR 0051's "is the late gap the price of our early lead?" test (hockey, your own leagues, ESPN cookies
# needed). For each team-season it replays the draft with one team on the real picks, on our board, or on
# the real picks to round 5 or 10 and our board after, and writes the points by round to
# OUT/cum_<room>.json (aggregates are averaged by hand or with the ADR's table). Nothing league-specific
# is printed.
#
#   OUT=/tmp ROOM=real script/late_gap_matched.rb   # the other teams draft as they did
#   OUT=/tmp ROOM=same script/late_gap_matched.rb   # the other teams draft by our board

require "bundler/setup"
require "json"
require_relative "../lib/draft_tools/web"

class HybridBacktest < DraftTools::Backtest
  attr_accessor :cut
  def strategy_for(strategies, team_id)
    s = strategies.is_a?(Symbol) ? strategies : strategies.fetch(team_id, :real)
    s
  end

  def choose(strategy, pick, taken, rosters)
    return super(pick.round <= cut ? :real : :ours, pick, taken, rosters) if strategy == :hybrid
    super
  end
end

src = DraftTools::Web::LeagueSource.new
ids = src.leagues(:hockey, season: 2027).map { it[:league_id] }
rs = DraftTools::Web::ReviewSource.new
out = []
ids.each_with_index do |lid, li|
  (2022..2026).each do |season|
    rep = (rs.backtest(:hockey, lid, season: season) rescue next)
    base = rep.instance_variable_get(:@backtest)
    g = ->(n) { base.instance_variable_get(n) }
    kw = {picks: g[:@picks], board: g[:@board], eligibility: g[:@eligibility], points: g[:@points], starting_slots: g[:@slots], flex: g[:@flex], games: g[:@games], season_games: g[:@season_games], position_limits: g[:@limits]}
    bt = HybridBacktest.new(**kw, shape: %i[goalies_first no_depth_defense])
    n = bt.team_ids.size
    byround = ->(cs) { cs.reject(&:keeper).group_by { (it.overall_pick - 1) / n + 1 }.transform_values { |l| l.sum(&:points) } }
    low = ->(cs) { cs.reject(&:keeper).select { it.points < 20 }.group_by { (it.overall_pick - 1) / n + 1 }.transform_values(&:size) }
    record = lambda do |who, season, t, choices|
      {who: who, season: season, t: t, rounds: byround.(choices), low: low.(choices)}
    end
    bt.team_ids.each do |t|
      others = bt.team_ids.to_h { [it, (ENV["ROOM"] == "same") ? :ours : :real] }
      out << record.("real", season, t, bt.run(others.merge(t => :real))[t])
      out << record.("ours", season, t, bt.run(others.merge(t => :ours))[t])
      [5, 10].each do |k|
        bt.cut = k
        out << record.("hybrid#{k}", season, t, bt.run(others.merge(t => :hybrid))[t])
      end
    end
    warn "done #{li} #{season}"
  end
end
File.write("#{ENV.fetch("OUT")}/cum_#{ENV.fetch("ROOM", "real")}.json", JSON.dump(out))
