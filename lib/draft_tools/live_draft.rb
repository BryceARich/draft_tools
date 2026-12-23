# frozen_string_literal: true

module DraftTools
  # A draft in progress, run offline from a {DraftSnapshot} (ADR 0007): who is on the clock, who is
  # gone, and for any team the best players left overall and for each starting slot it still needs.
  # Picks can be made by hand, taken back, or made for the other teams by a strategy so a mock draft
  # can be run alone.
  #
  # Order is a snake: round one in the snapshot's team order, round two reversed, and so on.
  #
  # @example A mock draft where the others take the best by projection
  #   draft = DraftTools::LiveDraft.new(snapshot)
  #   draft.auto_until_turn(team_id: snapshot.my_team_id)
  #   draft.pick(draft.best_available.first.player_id)
  class LiveDraft
    # One pick made.
    #
    # @!attribute [r] overall_pick
    #   @return [Integer] counting from 1
    # @!attribute [r] round
    #   @return [Integer]
    # @!attribute [r] team_id
    #   @return [Integer]
    # @!attribute [r] player_id
    #   @return [Integer]
    Pick = Struct.new(:overall_pick, :round, :team_id, :player_id, keyword_init: true)

    # One position's column on the live board.
    #
    # @!attribute [r] slot
    #   @return [String] the position, such as +"C"+
    # @!attribute [r] players
    #   @return [Array<DraftSnapshot::Player>] the best left at the position, best value first
    # @!attribute [r] open
    #   @return [Boolean] false when the team has no starting slot left that this position can fill
    PositionColumn = Struct.new(:slot, :players, :open, keyword_init: true)

    # Strategies the other teams can use in a mock.
    OPPONENT_STRATEGIES = %i[best_overall ours].freeze

    # @return [DraftSnapshot]
    attr_reader :snapshot
    # @return [Array<Pick>] the picks made, in order
    attr_reader :picks

    # @param snapshot [DraftSnapshot]
    def initialize(snapshot)
      @snapshot = snapshot
      @by_id = snapshot.players.to_h { [it.player_id, it] }
      @picks = []
      @keepers = snapshot.keepers.group_by { it[:team_id] }.transform_values { |list| list.map { it[:player_id] } }
      @gone = snapshot.keepers.to_h { [it[:player_id], true] }
    end

    # @return [Integer] picks the whole draft has
    def total_picks
      snapshot.teams.size * snapshot.rounds
    end

    # @return [Boolean] whether every pick has been made
    def done?
      picks.size >= total_picks || available.empty?
    end

    # The team that picks next.
    #
    # @return [Integer, nil] a team ID, or +nil+ when the draft is done
    def on_the_clock
      return if done?

      team_for_pick(picks.size)
    end

    # The team that makes a pick, counting from 0, in the snake.
    #
    # @param index [Integer] picks before it; 0 is the first pick
    # @return [Integer] a team ID
    def team_for_pick(index)
      order = snapshot.teams.map { it[:id] }
      round, spot = index.divmod(order.size)
      round.odd? ? order.reverse[spot] : order[spot]
    end

    # @return [Integer] the round of the next pick, from 1
    def round
      picks.size / snapshot.teams.size + 1
    end

    # @param team_id [Integer]
    # @return [Array<Integer>] the team's players: keepers, then picks
    def roster(team_id)
      Array(@keepers[team_id]) + picks.select { it.team_id == team_id }.map(&:player_id)
    end

    # Picks the player for the team on the clock.
    #
    # @param player_id [Integer]
    # @return [Pick]
    # @raise [ArgumentError] if the draft is over, the player isn't on the board or is already taken
    def pick(player_id)
      team = on_the_clock or raise ArgumentError, "the draft is over"
      raise ArgumentError, "no such player on the board" unless @by_id.key?(player_id)
      raise ArgumentError, "that player is already taken" if @gone[player_id]

      made = Pick.new(overall_pick: picks.size + 1, round: round, team_id: team, player_id: player_id)
      picks << made
      @gone[player_id] = true
      made
    end

    # Takes back the last pick.
    #
    # @return [Pick, nil] the pick undone, or +nil+ if none were made
    def undo
      last = picks.pop or return
      @gone.delete(last.player_id)
      last
    end

    # Players nobody has taken, best value first.
    #
    # @return [Array<DraftSnapshot::Player>]
    def available
      snapshot.players.reject { @gone[it.player_id] }
    end

    # @param limit [Integer]
    # @return [Array<DraftSnapshot::Player>] the best value left
    def best_available(limit = 10)
      available.first(limit)
    end

    # Starting slots a team hasn't filled: positions before flex slots.
    #
    # @param team_id [Integer]
    # @return [Array<String>]
    def open_slots(team_id)
      left = snapshot.starting_slots.dup
      roster(team_id).each do |id|
        slot = slots_of(id).select { left.fetch(it, 0).positive? }.min_by { snapshot.flex.fetch(it, []).size }
        left[slot] -= 1 if slot
      end
      left.select { |_, count| count.positive? }.keys
    end

    # The best players left for each starting slot a team still needs.
    #
    # @param team_id [Integer]
    # @param limit [Integer] per slot
    # @return [Hash{String => Array<DraftSnapshot::Player>}]
    def best_for_open_slots(team_id, limit = 3)
      pool = available
      open_slots(team_id).to_h { |slot| [slot, pool.select { it.slots.include?(slot) }.first(limit)] }
    end

    # The players left, one column per position that has a starting slot, best take first. A flex
    # player appears under each position he can fill, never under the flex slot itself (ADR 0007).
    # Columns are ordered by their best player's value, so the order changes after every pick; a
    # position with nobody left goes last.
    #
    # @param limit [Integer] players per column
    # @param team_id [Integer, nil] when given, columns the team cannot use any more are marked not open
    # @param name [String] when not empty, only players whose name contains it (any case)
    # @return [Array<PositionColumn>]
    def by_position(limit = 8, team_id: nil, name: "")
      pool = available
      pool = pool.select { it.name.downcase.include?(name.downcase) } unless name.empty?
      needs = team_id && open_slots(team_id)
      positions = snapshot.starting_slots.keys - snapshot.flex.keys
      columns = positions.map do |slot|
        open = needs.nil? || needs.any? { it == slot || snapshot.flex.fetch(it, []).include?(slot) }
        PositionColumn.new(slot: slot, players: pool.select { it.slots.include?(slot) }.first(limit), open: open)
      end
      columns.each_with_index.sort_by { |col, i| [-(col.players.first&.value || -Float::INFINITY), i] }.map(&:first)
    end

    # Makes picks for every other team until +team_id+ is on the clock.
    #
    # @param team_id [Integer] usually the user's team
    # @param strategy [Symbol] one of {OPPONENT_STRATEGIES}
    # @return [Array<Pick>] the picks made
    # @raise [ArgumentError] for an unknown strategy
    def auto_until_turn(team_id:, strategy: :best_overall)
      raise ArgumentError, "unknown strategy #{strategy.inspect}" unless OPPONENT_STRATEGIES.include?(strategy)

      made = []
      while (current = on_the_clock) && current != team_id
        made << pick(choose(strategy, current).player_id)
      end
      made
    end

    # @param team_id [Integer]
    # @return [Hash{String => Integer}] position => count on the roster, for roster-balance checks
    def position_counts(team_id)
      roster(team_id).each_with_object(Hash.new(0)) { |id, counts| counts[slots_of(id).first] += 1 }
    end

    # @param player_id [Integer]
    # @return [DraftSnapshot::Player, nil]
    def player(player_id)
      @by_id[player_id]
    end

    private

    def slots_of(id)
      Array(@by_id[id]&.slots)
    end

    def choose(strategy, team)
      case strategy
      when :best_overall then available.max_by(&:projected_points)
      when :ours
        open = open_slots(team)
        available.find { (open & it.slots).any? } || available.first
      end
    end
  end
end
