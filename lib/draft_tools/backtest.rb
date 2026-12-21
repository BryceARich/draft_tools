# frozen_string_literal: true

module DraftTools
  # Replays a past draft with different strategies and scores the picks by the points the players
  # went on to score (ADR 0024 in +docs/adr/0024-backtest-simulation.md+).
  #
  # Picks go in the real draft's order. Each pick takes the best player left under that team's
  # strategy, and a player is gone once anyone takes him. Keepers stay where they were and are never
  # scored. It fetches nothing: give it the draft, the board and each player's points, so specs and
  # demo mode run on plain data and nothing league-specific is stored.
  #
  # Strategies:
  # - +:real+ the pick actually made (if the player is already gone, +:highest_drafted+)
  # - +:ours+ the board's best value among players for a slot the team still needs, else the best overall
  # - +:best_overall+ the highest blended points, ignoring slots (a room that drafts by projections)
  # - +:highest_drafted+ whoever went earliest in the real draft among those left
  # - anything you add with +custom:+ (a later +:tiers+ strategy plugs in here, see {Context})
  #
  # @example Our board against the real picks, one team at a time
  #   backtest = DraftTools::Backtest.new(picks: draft.picks, board: result.rows, eligibility: eligibility,
  #     points: points, starting_slots: settings[:roster_slots].except("BE", "IR"))
  #   backtest.league_summary(%i[real ours highest_drafted])[:totals] # => {real: 9120.5, ours: 9602.1, ...}
  class Backtest
    # The strategies a team can use.
    STRATEGIES = %i[real ours best_overall highest_drafted].freeze

    # What a custom strategy sees when it picks: the pick being made and the state of the draft so far.
    #
    # @!attribute [r] pick
    #   @return [#overall_pick, #team_id] the real pick whose turn it is
    # @!attribute [r] left
    #   @return [Array<ValueBoard::Row>] the board's players nobody has taken yet
    # @!attribute [r] roster
    #   @return [Array<Integer>] the player IDs this team already has, keepers included
    # @!attribute [r] open_slots
    #   @return [Array<String>] starting slots this team hasn't filled
    # @!attribute [r] eligibility
    #   @return [Hash{Integer => Array<String>}] ESPN player ID => slot names
    Context = Struct.new(:pick, :left, :roster, :open_slots, :eligibility, keyword_init: true)

    # The share of a full season a player must play to count as healthy in the +healthy+ totals (ADR 0045).
    HEALTHY_SHARE = 0.8

    # A goalie's full season is this share of his team's games (a starter's, {ValueBoard::GOALIE_ROLES}).
    GOALIE_STARTER_SHARE = ValueBoard::GOALIE_ROLES.fetch(:starter)

    # One pick in a replay.
    #
    # @!attribute [r] overall_pick
    #   @return [Integer]
    # @!attribute [r] team_id
    #   @return [Integer]
    # @!attribute [r] player_id
    #   @return [Integer]
    # @!attribute [r] points
    #   @return [Float] the player's points that season; 0 for a player with no line
    # @!attribute [r] keeper
    #   @return [Boolean] kept, not chosen: left out of every total
    Choice = Struct.new(:overall_pick, :team_id, :player_id, :points, :keeper, keyword_init: true)

    # One pick of the real draft, with the best players still there when it was made.
    #
    # @!attribute [r] overall_pick
    #   @return [Integer]
    # @!attribute [r] team_id
    #   @return [Integer]
    # @!attribute [r] taken
    #   @return [Integer] the player actually picked
    # @!attribute [r] best_overall
    #   @return [Integer, nil] the board's best value among those left
    # @!attribute [r] best_by_slot
    #   @return [Hash{String => Integer}] open slot => the board's best player left who fills it
    # @!attribute [r] points
    #   @return [Hash{Symbol, String => Float}] +:taken+, +:best_overall+ and each slot's player => points
    PickView = Struct.new(:overall_pick, :team_id, :taken, :best_overall, :best_by_slot, :points, keyword_init: true)

    # @param picks [Array<#overall_pick, #team_id, #player_id, #keeper>] the real draft
    # @param board [Array<ValueBoard::Row>] the board for that season, any order
    # @param eligibility [Hash{Integer => Array<String>}] ESPN player ID => slot names
    # @param points [Hash{Integer => Numeric}] ESPN player ID => points that season; missing is 0
    # @param starting_slots [Hash{String => Integer}] slot => count per team, without bench or IR
    # @param flex [Hash{String => Array<String>}] slots that take more than one position
    #   (+ValueBoard::FLEX_SLOTS+ for the game), so a position is filled before a flex slot
    # @param games [Hash{Integer => Numeric}] ESPN player ID => games played that season, for the
    #   +healthy+ totals; a player missing here counts as healthy
    # @param season_games [Integer, nil] games per team that season; with +games+, a skater who played
    #   under {HEALTHY_SHARE} of it missed time, a goalie under {HEALTHY_SHARE} of {GOALIE_STARTER_SHARE} of it
    # @param custom [Hash{Symbol => #call}] extra strategies by name. Each is called with a {Context} and
    #   returns the player ID to take, or +nil+ to fall back to the best overall on the board. This is
    #   where a tier- and run-aware strategy (ADR 0026, once approved) plugs in with no change here.
    # @raise [ArgumentError] if a custom name is already a built-in strategy
    def initialize(picks:, board:, eligibility:, points:, starting_slots:, flex: ValueBoard::FLEX_SLOTS.fetch(:hockey),
      games: {}, season_games: nil, custom: {})
      clash = custom.keys & STRATEGIES
      raise ArgumentError, "custom strategy names already built in: #{clash.join(", ")}" unless clash.empty?

      @custom = custom
      @games = games
      @season_games = season_games
      @picks = picks.sort_by(&:overall_pick)
      @board = board
      @value = board.to_h { [it.player_id, it.value] }
      @blended = board.to_h { [it.player_id, it.projected_points] }
      @eligibility = eligibility
      @points = points
      @slots = starting_slots
      @flex = flex
      @drafted_rank = @picks.reject(&:keeper).to_h { [it.player_id, it.overall_pick] }
    end

    # Every strategy a team can use here: the built-in ones, then any custom ones.
    #
    # @return [Array<Symbol>]
    def available_strategies
      STRATEGIES + @custom.keys
    end

    # Every team in the draft.
    #
    # @return [Array<Integer>]
    def team_ids
      @picks.map(&:team_id).uniq.sort
    end

    # One replay.
    #
    # @param strategies [Hash{Integer => Symbol}, Symbol] team ID => strategy, or one for every team;
    #   a team not named takes +:real+
    # @return [Hash{Integer => Array<Choice>}] team ID => its picks in order; a pick is skipped if nobody
    #   is left to take
    # @raise [ArgumentError] for an unknown strategy
    def run(strategies)
      taken = kept
      rosters = Hash.new { |hash, id| hash[id] = [] }
      out = Hash.new { |hash, id| hash[id] = [] }
      @picks.each do |pick|
        id = pick.keeper ? pick.player_id : choose(strategy_for(strategies, pick.team_id), pick, taken, rosters)
        next unless id # nobody left to take

        taken[id] = true
        rosters[pick.team_id] << id
        out[pick.team_id] << Choice.new(overall_pick: pick.overall_pick, team_id: pick.team_id, player_id: id,
          points: @points.fetch(id, 0).to_f, keeper: pick.keeper ? true : false)
      end
      out
    end

    # Total points of a team's chosen players in a replay, keepers left out.
    #
    # @param choices [Array<Choice>]
    # @return [Float]
    def total(choices, healthy: false)
      choices = choices.reject(&:keeper)
      choices = choices.select { healthy?(it.player_id) } if healthy
      choices.sum(&:points)
    end

    # Whether a player played enough of the season to count as healthy; true when games aren't known.
    #
    # @param player_id [Integer]
    # @return [Boolean]
    def healthy?(player_id)
      played = @games[player_id]
      return true unless played && @season_games

      full = @season_games * (Array(@eligibility[player_id]).include?("G") ? GOALIE_STARTER_SHARE : 1)
      played >= HEALTHY_SHARE * full
    end

    # Each strategy tried on one team at a time, against the other teams' behaviour, added up across
    # the league (run 1 and 2 of the ADR).
    #
    # @param strategies [Array<Symbol>] to compare, such as +%i[real ours highest_drafted]+
    # @param opponents [Symbol] what every other team does: +:real+, or any strategy
    # @param healthy [Boolean] leave out players who missed time ({#healthy?})
    # @return [Hash] +:totals+ strategy => league total, +:by_team+ strategy => team ID => total
    def league_summary(strategies, opponents: :real, healthy: false)
      by_team = strategies.to_h do |strategy|
        [strategy, team_ids.to_h { |id| [id, total(run(team_ids.to_h { [it, opponents] }.merge(id => strategy)).fetch(id, []), healthy: healthy)] }]
      end
      {totals: by_team.transform_values { it.values.sum }, by_team: by_team}
    end

    # Run 3: every team drafts with one strategy.
    #
    # @param strategy [Symbol]
    # @return [Hash] +:totals+ team ID => points, +:league+ their sum, +:by_position+ draft position
    #   (1 is the team with the first real pick) => points; shows how much where you pick matters
    #   when nobody outdrafts anyone
    def everyone(strategy)
      totals = run(strategy).transform_values { total(it) }
      totals = team_ids.to_h { [it, totals.fetch(it, 0.0)] }
      {totals: totals, league: totals.values.sum,
       by_position: draft_order.each_with_index.to_h { |id, i| [i + 1, totals.fetch(id)] }}
    end

    # Run 2: one team at a time against rooms that draft in other ways (ADR 0024).
    #
    # @param strategies [Array<Symbol>] what the team tries
    # @param opponent_modes [Array<Symbol>] how every other team drafts, each a strategy
    # @param healthy [Boolean] leave out players who missed time
    # @return [Hash{Symbol => Hash}] opponent mode => {#league_summary}
    # @example
    #   backtest.against_opponents(%i[real ours], %i[ours best_overall])[:best_overall][:totals][:ours]
    def against_opponents(strategies, opponent_modes, healthy: false)
      opponent_modes.to_h { [it, league_summary(strategies, opponents: it, healthy: healthy)] }
    end

    # Teams in the order of their first real pick, which is their draft position.
    #
    # @return [Array<Integer>]
    def draft_order
      first = @picks.reject(&:keeper).map(&:team_id).uniq
      first + (team_ids - first)
    end

    # The real draft pick by pick, with the board's best players still available.
    #
    # @return [Array<PickView>] keepers left out
    def pick_views
      taken = kept
      rosters = Hash.new { |hash, id| hash[id] = [] }
      @picks.filter_map do |pick|
        view = view_of(pick, taken, rosters) unless pick.keeper
        taken[pick.player_id] = true
        rosters[pick.team_id] << pick.player_id
        view
      end
    end

    private

    # Kept players are on their teams from the start, so no replay can take them early.
    def kept
      @picks.select(&:keeper).to_h { [it.player_id, true] }
    end

    def strategy_for(strategies, team_id)
      strategy = strategies.is_a?(Symbol) ? strategies : strategies.fetch(team_id, :real)
      raise ArgumentError, "unknown strategy #{strategy.inspect}" unless available_strategies.include?(strategy)

      strategy
    end

    def choose(strategy, pick, taken, rosters)
      case strategy
      when :real then taken[pick.player_id] ? highest_drafted(taken) : pick.player_id
      when :ours then best_for_need(taken, rosters[pick.team_id]) || best_overall_value(taken) || highest_drafted(taken)
      when :best_overall then @board.reject { taken[it.player_id] }.max_by(&:projected_points)&.player_id || highest_drafted(taken)
      when :highest_drafted then highest_drafted(taken)
      else custom_choice(strategy, pick, taken, rosters[pick.team_id])
      end
    end

    # A custom strategy's pick; the best overall, then the earliest drafted, if it names no one, or one already gone or not on the board.
    def custom_choice(strategy, pick, taken, roster)
      left = @board.reject { taken[it.player_id] }
      context = Context.new(pick: pick, left: left, roster: roster.dup, open_slots: open_slots(roster),
        eligibility: @eligibility)
      id = @custom.fetch(strategy).call(context)
      (id if left.any? { it.player_id == id }) || best_overall_value(taken) || highest_drafted(taken)
    end

    def highest_drafted(taken)
      @drafted_rank.reject { |id, _| taken[id] }.min_by { |_, rank| rank }&.first
    end

    def best_overall_value(taken)
      @board.reject { taken[it.player_id] }.max_by(&:value)&.player_id
    end

    def best_for_need(taken, roster)
      open = open_slots(roster)
      @board.reject { taken[it.player_id] || (open & Array(@eligibility[it.player_id])).empty? }.max_by(&:value)&.player_id
    end

    # Starting slots a roster hasn't filled: positions are filled before flex slots.
    def open_slots(roster)
      left = @slots.dup
      roster.each do |id|
        slot = Array(@eligibility[id]).select { left.fetch(it, 0).positive? }.min_by { @flex.fetch(it, []).size }
        left[slot] -= 1 if slot
      end
      left.select { |_, count| count.positive? }.keys
    end

    def view_of(pick, taken, rosters)
      left = @board.reject { taken[it.player_id] }
      by_slot = open_slots(rosters[pick.team_id]).to_h do |slot|
        [slot, left.select { Array(@eligibility[it.player_id]).include?(slot) }.max_by(&:value)&.player_id]
      end.compact
      overall = left.max_by(&:value)&.player_id
      ids = {taken: pick.player_id, best_overall: overall}.merge(by_slot)
      PickView.new(overall_pick: pick.overall_pick, team_id: pick.team_id, taken: pick.player_id, best_overall: overall,
        best_by_slot: by_slot, points: ids.compact.transform_values { @points.fetch(it, 0).to_f })
    end
  end
end
