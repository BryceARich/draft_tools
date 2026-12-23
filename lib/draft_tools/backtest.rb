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
  # - +:real+ the pick actually made; if the player is already gone, the team takes what the +displaced+
  #   rule says (our board's best for a slot it needs, by default). That makes the room around a
  #   replayed team lean toward our board, so compare strategies in the same room as well ({#league_summary}).
  # - +:ours+ the board's best value among players for a slot the team still needs, else the best overall
  # - +:best_overall+ the highest blended points, ignoring slots (a room that drafts by projections)
  # - +:highest_drafted+ whoever went earliest in the real draft among those left
  #
  # @example Our board against the real picks, one team at a time
  #   backtest = DraftTools::Backtest.new(picks: draft.picks, board: result.rows, eligibility: eligibility,
  #     points: points, starting_slots: settings[:roster_slots].except("BE", "IR"))
  #   backtest.league_summary(%i[real ours highest_drafted])[:totals] # => {real: 9120.5, ours: 9602.1, ...}
  class Backtest
    # The strategies a team can use.
    STRATEGIES = %i[real ours best_overall highest_drafted].freeze

    # What a team does when its real pick has been taken by another team's replayed strategy.
    DISPLACED_RULES = %i[board projection earliest tiers].freeze

    # How our board ranks the players it may take: +:value+ the highest value (the default), +:tiers+ the best
    # player at the position where waiting costs most (ADR 0026). +:tiers+ is opt-in and football-leaning: on
    # the maintainer's leagues it raised football's best lineup 4.3% but cut its pick total 9%, and it cut
    # hockey's pick total 3.5%, so use it for football only.
    RANKINGS = %i[value tiers].freeze

    # How much of a position's recent share of picks, against its share of open roster demand, counts in the
    # expected takes of the +:tiers+ ranking. A placeholder the backtest tunes.
    RECENT_WEIGHT = 0.5

    # Drafting-shape rules for +:ours+ (ADR 0051 items 3 and 4): +:goalies_first+ fills the open goalie
    # slots before anything else; +:no_depth_defense+ takes a defenseman past the starting defense slots
    # only when his projected points beat every other player left (a defenseman's value over his own replacement
    # level can be higher than a forward's points).
    #
    # Football (ADR 0101): +:skill_depth+ takes a player who plays none of {SKILL_DEPTH} only while a starting
    # slot is open that he can fill, so past the starters the bench is RB, WR and TE depth, not a second QB,
    # a kicker or a defense.
    SHAPES = %i[goalies_first no_depth_defense skill_depth].freeze

    # The drafting shape each game's backtest uses for +:ours+ (ADR 0101): football benches RB/WR/TE depth only.
    GAME_SHAPES = {hockey: [].freeze, football: %i[skill_depth].freeze}.freeze

    # The football positions worth benching (ADR 0101): the ones a flex slot takes.
    SKILL_DEPTH = %w[RB WR TE].freeze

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
    # @param position_limits [Hash{String => Integer}] position => most players a roster may hold,
    #   counting keepers (+settings[:position_limits]+); a position missing or at 0 is unlimited. No
    #   strategy takes a player whose every limited position is full.
    # @param displaced [Symbol] how a team whose real pick was taken by another team's replayed strategy
    #   ranks what is left: +:board+ (the default) our board's best player for a slot it needs, as +:ours+
    #   does; +:projection+ the best blended projection; +:earliest+ the earliest drafted player, which is
    #   how earlier versions replayed it and cascades through the later picks (ADR 0051); +:tiers+ the best
    #   player at the position where waiting costs most, for a slot it needs
    # @param same_kind [Boolean] restrict that choice to the kind of player the team was after, as a person
    #   who wanted a goalie this turn still takes one (a goalie for a goalie, a defenseman for a
    #   defenseman, any forward for a forward, as hockey's flex slots group them); if none of that kind is
    #   left the restriction is dropped. It combines with any +displaced+ ranking.
    # @param shape [Array<Symbol>] drafting-shape rules for +:ours+, from {SHAPES}; none by default
    # @param ranking [Symbol] how +:ours+ ranks the players it may take, from {RANKINGS}; +:value+ by default.
    #   +:tiers+ is opt-in and football-leaning (it lowers hockey's pick total, ADR 0026)
    # @raise [ArgumentError] for an unknown rule
    def initialize(picks:, board:, eligibility:, points:, starting_slots:, flex: ValueBoard::FLEX_SLOTS.fetch(:hockey),
      games: {}, season_games: nil, position_limits: {}, displaced: :board, same_kind: false, shape: [], ranking: :value)
      raise ArgumentError, "unknown displaced rule #{displaced.inspect}" unless DISPLACED_RULES.include?(displaced)
      raise ArgumentError, "unknown ranking #{ranking.inspect}" unless RANKINGS.include?(ranking)

      unknown = Array(shape) - SHAPES
      raise ArgumentError, "unknown drafting shape #{unknown.first.inspect}" if unknown.any?

      @options = {picks: picks, board: board, eligibility: eligibility, points: points, starting_slots: starting_slots,
        flex: flex, games: games, season_games: season_games, position_limits: position_limits, displaced: displaced,
        same_kind: same_kind, shape: shape, ranking: ranking}.freeze
      @shape = Array(shape)
      @displaced = displaced
      @same_kind = same_kind
      @ranking = ranking
      @limits = position_limits.to_h { |pos, limit| [pos.to_s, limit.to_i] }.select { |_, limit| limit.positive? }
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

    # The arguments this replay was built with, so another one can start from the same data with a rule
    # changed: +Backtest.new(**backtest.options, shape: [...])+.
    #
    # @return [Hash{Symbol => Object}]
    attr_reader :options

    # Every team in the draft.
    #
    # @return [Array<Integer>]
    def team_ids
      @picks.map(&:team_id).uniq.sort
    end

    # Each team's place in the draft: 1 for the team with the earliest real pick that isn't a keeper. A team
    # with no pick of its own (every player kept) goes last.
    #
    # @return [Hash{Integer => Integer}] team ID => draft position
    def draft_positions
      firsts = @picks.reject(&:keeper).group_by(&:team_id).transform_values { |picks| picks.map(&:overall_pick).min }
      team_ids.sort_by { [firsts.fetch(it, Float::INFINITY), it] }.each_with_index.to_h { |team, index| [team, index + 1] }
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
      rosters = kept_rosters
      out = Hash.new { |hash, id| hash[id] = [] }
      @order = []
      @picks.each do |pick|
        id = pick.keeper ? pick.player_id : choose(strategy_for(strategies, pick.team_id), pick, taken, rosters)
        next unless id # nobody left to take

        taken[id] = true
        @order << id
        rosters[pick.team_id] << id unless pick.keeper # keepers are on their rosters from the start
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

    # The points of a team's best lineup from its picks, keepers left out: the most points any assignment
    # of players to the league's starting slots can reach, a position slot taking a player who plays it and
    # a flex slot (+F+, +UTIL+) one who fits it. A bench player counts only as much as he would have
    # played (ADR 0051). Players are tried best first and kept while everyone kept can still be placed,
    # which gives the best lineup because the placements form a matroid.
    #
    # @param choices [Array<Choice>]
    # @param healthy [Boolean] leave out players who missed time ({#healthy?})
    # @return [Float]
    # @example
    #   backtest.lineup_total(backtest.run(:ours).fetch(team_id))
    def lineup_total(choices, healthy: false)
      choices = choices.reject(&:keeper)
      choices = choices.select { healthy?(it.player_id) } if healthy
      places = @slots.flat_map { |slot, count| [slot] * count }
      holder = {}
      choices.sort_by { -it.points }.each { |choice| place(choice, places, holder, {}) }
      holder.values.sum(&:points)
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
    # @param lineup [Boolean] score each team's best lineup ({#lineup_total}) instead of its pick total
    # @return [Hash] +:totals+ strategy => league total, +:by_team+ strategy => team ID => total
    def league_summary(strategies, opponents: :real, healthy: false, lineup: false)
      score = lineup ? method(:lineup_total) : method(:total)
      by_team = strategies.to_h do |strategy|
        [strategy, team_ids.to_h { |id| [id, score.call(run(team_ids.to_h { [it, opponents] }.merge(id => strategy)).fetch(id, []), healthy: healthy)] }]
      end
      {totals: by_team.transform_values { it.values.sum }, by_team: by_team}
    end

    # Run 3: every team drafts with one strategy.
    #
    # @param strategy [Symbol]
    # @param lineup [Boolean] score each team's best lineup ({#lineup_total}) instead of its pick total
    # @return [Hash] +:totals+ team ID => points, +:league+ their sum
    def everyone(strategy, lineup: false)
      score = lineup ? method(:lineup_total) : method(:total)
      totals = run(strategy).transform_values { score.call(it) }
      {totals: totals, league: totals.values.sum}
    end

    # The real draft pick by pick, with the board's best players still available.
    #
    # @return [Array<PickView>] keepers left out
    def pick_views
      taken = kept
      rosters = kept_rosters
      @picks.filter_map do |pick|
        view = view_of(pick, taken, rosters) unless pick.keeper
        taken[pick.player_id] = true
        rosters[pick.team_id] << pick.player_id unless pick.keeper
        view
      end
    end

    private

    # Kept players are on their teams from the start, so no replay can take them early.
    def kept
      @picks.select(&:keeper).to_h { [it.player_id, true] }
    end

    # Each team's keepers: they are on its roster from the start, so limits and open slots count them
    # before their own pick comes up.
    def kept_rosters
      rosters = Hash.new { |hash, id| hash[id] = [] }
      @picks.select(&:keeper).each { rosters[it.team_id] << it.player_id }
      rosters
    end

    def strategy_for(strategies, team_id)
      strategy = strategies.is_a?(Symbol) ? strategies : strategies.fetch(team_id, :real)
      raise ArgumentError, "unknown strategy #{strategy.inspect}" unless STRATEGIES.include?(strategy)

      strategy
    end

    def choose(strategy, pick, taken, rosters)
      roster = rosters[pick.team_id]
      case strategy
      when :real then taken[pick.player_id] ? displaced_choice(pick, taken, roster) : pick.player_id
      when :ours
        choice = unless @shape.empty?
          shaped_taken = shaped(taken, roster)
          best_for_need(shaped_taken, roster, pick) || best_overall_value(shaped_taken, roster, pick)
        end
        choice || best_for_need(taken, roster, pick) || best_overall_value(taken, roster, pick) || highest_drafted(taken, roster)
      when :best_overall
        full = full_check(roster)
        @board.reject { taken[it.player_id] || full.call(it.player_id) }.max_by(&:projected_points)&.player_id ||
          highest_drafted(taken, roster)
      when :highest_drafted then highest_drafted(taken, roster)
      end
    end

    # Finds a place in the lineup for a player, moving those already placed if that makes room.
    def place(choice, places, holder, seen)
      places.each_index do |i|
        next if seen[i] || !fits_slot?(choice.player_id, places[i])

        seen[i] = true
        if holder[i].nil? || place(holder[i], places, holder, seen)
          holder[i] = choice
          return true
        end
      end
      false
    end

    # Whether a player can fill a lineup slot: a position he plays, or a flex slot that takes one of his
    # positions (ESPN also lists the flex slots a skater fits in his eligibility).
    def fits_slot?(id, slot)
      slots = Array(@eligibility[id])
      slots.include?(slot) || (@flex.key?(slot) && (@flex.fetch(slot) & slots).any?)
    end

    # The positions a player counts toward, from his eligible slots: ESPN also lists the bench, injured
    # reserve and flex slots (+F+, +UTIL+, +FLEX+) he can sit in, which are not positions and have no limit.
    def positions_of(id)
      Array(@eligibility[id]) - [ValueBoard::BENCH, ValueBoard::INJURED_RESERVE, "UTIL"] - @flex.keys
    end

    # A test of whether a roster has no room for a player under the league's position limits: each position
    # he plays is limited and already full. A player with any unlimited position fits. Roster players are
    # counted at the first position of theirs that still has room, so a centre-winger fills a winger spot
    # once centres are full, as the board's own count does.
    #
    # @return [#call] player ID => Boolean
    def full_check(roster)
      return ->(_id) { false } if @limits.empty?

      counts = Hash.new(0)
      roster.each do |id|
        slots = positions_of(id)
        slot = slots.find { !@limits.key?(it) || counts[it] < @limits.fetch(it) } || slots.first
        counts[slot] += 1 if slot
      end
      lambda do |id|
        slots = positions_of(id)
        !slots.empty? && slots.all? { @limits.key?(it) && counts[it] >= @limits.fetch(it) }
      end
    end

    # A team's pick when its real one is gone; see +displaced+ and +same_kind+.
    def displaced_choice(pick, taken, roster)
      full = full_check(roster)
      kind = kind_of(pick.player_id) if @same_kind
      fits = ->(id) { !taken[id] && !full.call(id) }
      pool = @board.select { fits.call(it.player_id) && (kind.nil? || (kind_of(it.player_id).to_a & kind).any?) }
      pool = @board.select { fits.call(it.player_id) } if pool.empty? # none of that kind left
      case @displaced
      when :projection then pool.max_by(&:projected_points)&.player_id
      when :tiers
        open = open_slots(roster)
        needed = pool.select { (open & Array(@eligibility[it.player_id])).any? }
        top(needed.empty? ? pool : needed, pick, taken, :tiers)
      when :earliest
        ids = pool.to_h { [it.player_id, true] }
        @drafted_rank.select { |id, _| ids[id] }.min_by { |_, rank| rank }&.first || pool.max_by(&:value)&.player_id
      else
        open = open_slots(roster)
        (pool.select { (open & Array(@eligibility[it.player_id])).any? }.max_by(&:value) || pool.max_by(&:value))&.player_id
      end || highest_drafted(taken, roster)
    end

    # The positions that count as the same kind as a player's: his own, and any position that sits in
    # exactly the same flex slots (a centre, left and right wing all fit +F+ and +UTIL+, a defenseman only
    # +UTIL+, so he stays alone). Memoized; +nil+ for a player with no position, which accepts anyone.
    def kind_of(id)
      @kinds ||= {}
      return @kinds[id] if @kinds.key?(id)

      own = positions_of(id)
      @kinds[id] = if own.empty?
        nil
      else
        member = ->(pos) { @flex.select { |_, takes| takes.include?(pos) }.keys }
        peers = @flex.values.flatten.uniq.select { member.call(it) == member.call(own.first) }
        own | peers
      end
    end

    def highest_drafted(taken, roster = [])
      full = full_check(roster)
      @drafted_rank.reject { |id, _| taken[id] || full.call(id) }.min_by { |_, rank| rank }&.first
    end

    def best_overall_value(taken, roster = [], pick = nil)
      full = full_check(roster)
      top(@board.reject { taken[it.player_id] || full.call(it.player_id) }, pick, taken, @ranking)
    end

    def best_for_need(taken, roster, pick = nil)
      open = open_slots(roster)
      full = full_check(roster)
      top(@board.reject { taken[it.player_id] || full.call(it.player_id) || (open & Array(@eligibility[it.player_id])).empty? },
        pick, taken, @ranking)
    end

    # The player to take from +pool+ by +ranking+: the highest value, or with +:tiers+ the best player at the
    # position where waiting costs most (ADR 0026): his value minus the value of the one expected to be
    # left at the team's next turn, from how many of that position the room has been taking. A position
    # the pool has no player for, or a team with no later pick, ranks by value alone.
    def top(pool, pick, taken, ranking)
      return pool.max_by(&:value)&.player_id unless ranking == :tiers && pick

      steps = picks_until_next(pick)
      share = takes_share(taken)
      groups = pool.group_by { position_key(it.player_id) }.reject { |position, _| position.nil? }
      return pool.max_by(&:value)&.player_id if groups.empty?

      _, list = groups.max_by do |position, players|
        values = players.map(&:value).sort.reverse
        [values.first - interpolate(values, steps * share.fetch(position, 0.0)), values.first] # ties go to value
      end
      list.max_by(&:value).player_id
    end

    def position_key(id)
      positions_of(id).first
    end

    # Picks until the team's next turn: 0 when it has none left.
    def picks_until_next(pick)
      later = @picks.find { it.overall_pick > pick.overall_pick && it.team_id == pick.team_id }
      later ? later.overall_pick - pick.overall_pick - 1 : 0
    end

    # Each position's expected share of the next picks: its share of the last +teams+ picks blended with its
    # share of the starting-slot demand still open league-wide (a flex slot's demand split among the positions
    # it takes).
    def takes_share(taken)
      teams = team_ids.size
      recent = @order.last(teams).map { position_key(it) }.tally
      taken_by = taken.keys.map { position_key(it) }.tally
      demand = Hash.new(0.0)
      @slots.each do |slot, count|
        members = @flex.fetch(slot, [slot])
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
    def interpolate(values, steps)
      low = steps.floor
      return values.last if low >= values.size - 1

      values[low] + (values[low + 1] - values[low]) * (steps - low)
    end

    # Players the drafting shape rules out for this pick, added to those already taken, or the goalie
    # alone while a goalie slot is open (+:goalies_first+).
    def shaped(taken, roster)
      full = full_check(roster)
      left = @board.reject { taken[it.player_id] || full.call(it.player_id) }
      rules_out = {}
      if @shape.include?(:goalies_first) && open_slots(roster).include?("G") && left.any? { goalie?(it.player_id) }
        left.each { rules_out[it.player_id] = true unless goalie?(it.player_id) }
      end
      if @shape.include?(:no_depth_defense) && roster.count { defense?(it) } >= @slots.fetch("D", 0)
        best_other = left.reject { defense?(it.player_id) }.map(&:projected_points).max
        left.each { rules_out[it.player_id] = true if defense?(it.player_id) && best_other && it.projected_points <= best_other }
      end
      if @shape.include?(:skill_depth)
        open = open_slots(roster)
        left.each { rules_out[it.player_id] = true if depth_only_past_starters?(it.player_id, open) }
      end
      rules_out.empty? ? taken : taken.merge(rules_out)
    end

    # A player who plays no {SKILL_DEPTH} position and has no open starting slot to fill (a flex slot such as
    # +OP+ counts), so taking him would only fill the bench.
    def depth_only_past_starters?(id, open)
      (positions_of(id) & SKILL_DEPTH).empty? && open.none? { fits_slot?(id, it) }
    end

    def goalie?(id)
      positions_of(id).include?("G")
    end

    # A defenseman who plays no forward position; a defenseman who also plays forward counts as a forward.
    def defense?(id)
      positions_of(id) == ["D"]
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
      roster = rosters[pick.team_id]
      full = full_check(roster)
      left = @board.reject { taken[it.player_id] || full.call(it.player_id) }
      by_slot = open_slots(roster).to_h do |slot|
        [slot, left.select { Array(@eligibility[it.player_id]).include?(slot) }.max_by(&:value)&.player_id]
      end.compact
      overall = left.max_by(&:value)&.player_id
      ids = {taken: pick.player_id, best_overall: overall}.merge(by_slot)
      PickView.new(overall_pick: pick.overall_pick, team_id: pick.team_id, taken: pick.player_id, best_overall: overall,
        best_by_slot: by_slot, points: ids.compact.transform_values { @points.fetch(it, 0).to_f })
    end
  end
end
