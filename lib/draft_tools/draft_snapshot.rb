# frozen_string_literal: true

require "json"
require "time"
require "fileutils"

module DraftTools
  # Everything a draft needs, taken once so the draft runs offline (ADR 0007): the value board for the
  # season being drafted, each player's slots, the league's roster slots and the draft's team order.
  # It is plain data with no cookies in it. A snapshot is derived from licensed and personal data, so it
  # lives outside the repo: {#save} refuses a path inside a git working tree.
  #
  # @example Save one and load it back
  #   snapshot = DraftTools::DraftSnapshot.new(game: :hockey, season: 2027, teams: [{id: 1, name: "A"}], ...)
  #   snapshot.save(File.join(Dir.home, ".draft_tools", "snapshots", "hockey-2027.json"))
  #   DraftTools::DraftSnapshot.load(path).players.size
  class DraftSnapshot
    # Raised when a snapshot would be written inside a git working tree.
    class InsideRepo < StandardError; end

    # A player on the board.
    #
    # @!attribute [r] player_id
    #   @return [Integer] ESPN's player ID
    # @!attribute [r] name
    #   @return [String]
    # @!attribute [r] slots
    #   @return [Array<String>] slot names the player can fill
    # @!attribute [r] projected_points
    #   @return [Float] the blended prediction
    # @!attribute [r] value
    #   @return [Float] the board's value over replacement
    Player = Struct.new(:player_id, :name, :slots, :projected_points, :value, keyword_init: true)

    # @return [Symbol] +:hockey+ or +:football+
    attr_reader :game
    # @return [Integer] ESPN's season ID
    attr_reader :season
    # @return [Array<Hash>] +{id:, name:}+ in round-one order
    attr_reader :teams
    # @return [Integer, nil] the user's team ID, if known
    attr_reader :my_team_id
    # @return [Hash{String => Integer}] starting slot => count per team
    attr_reader :starting_slots
    # @return [Integer] bench spots per team
    attr_reader :bench
    # @return [Hash{String => Array<String>}] flex slot => positions it takes
    attr_reader :flex
    # @return [Array<Player>] the board, best value first
    attr_reader :players
    # @return [Array<Hash>] keepers, +{team_id:, player_id:}+, on their teams before the draft
    attr_reader :keepers
    # @return [Integer, nil] ESPN's league ID, for listing saved snapshots
    attr_reader :league_id
    # @return [String, nil] the league's name
    attr_reader :league_name
    # @return [Array<Integer>, nil] team IDs in round-one pick order, or +nil+ when the order is the team list's
    attr_reader :draft_order
    # @return [Symbol] where the order comes from: +:team_list+ (ESPN had none), +:espn+, or +:randomized+ (a mock)
    attr_reader :order_source
    # @return [String, nil] when the order was read or drawn, an ISO 8601 time
    attr_reader :order_at

    # @param game [Symbol]
    # @param season [Integer]
    # @param teams [Array<Hash>] +{id:, name:}+ in round-one order
    # @param my_team_id [Integer, nil]
    # @param starting_slots [Hash{String => Integer}]
    # @param bench [Integer]
    # @param flex [Hash{String => Array<String>}]
    # @param players [Array<Player>]
    # @param keepers [Array<Hash>]
    # @param league_id [Integer, nil]
    # @param league_name [String, nil]
    # @param draft_order [Array<Integer>, nil] team IDs in round-one pick order
    # @param order_source [Symbol] see {#order_source}
    # @param order_at [String, nil] see {#order_at}
    def initialize(game:, season:, teams:, starting_slots:, players:, my_team_id: nil, bench: 0, flex: {}, keepers: [],
      league_id: nil, league_name: nil, draft_order: nil, order_source: :team_list, order_at: nil)
      @draft_order = draft_order
      @order_source = order_source.to_sym
      @order_at = order_at
      @league_id = league_id
      @league_name = league_name
      @game = game.to_sym
      @season = season
      @teams = teams
      @my_team_id = my_team_id
      @starting_slots = starting_slots
      @bench = bench
      @flex = flex
      @players = players.sort_by { -it.value }
      @keepers = keepers
    end

    # Team IDs in round-one pick order: the draft order if there is one, else the team list's order.
    #
    # @return [Array<Integer>]
    def order
      draft_order || teams.map { it[:id] }
    end

    # The same snapshot with a different round-one order.
    #
    # @param team_ids [Array<Integer>] every team once, first pick first
    # @param source [Symbol] +:espn+ or +:randomized+
    # @param at [Time] when it was read or drawn
    # @return [DraftSnapshot]
    # @raise [ArgumentError] unless +team_ids+ lists every team exactly once
    def with_order(team_ids, source:, at: Time.now)
      raise ArgumentError, "the order must list every team once" unless team_ids.sort == teams.map { it[:id] }.sort

      self.class.new(game: game, season: season, teams: teams, starting_slots: starting_slots, players: players,
        my_team_id: my_team_id, bench: bench, flex: flex, keepers: keepers, league_id: league_id,
        league_name: league_name, draft_order: team_ids, order_source: source, order_at: at.utc.iso8601)
    end

    # Picks each team makes: starting slots plus bench.
    #
    # @return [Integer]
    def rounds
      starting_slots.values.sum + bench
    end

    # @return [Hash] plain data for JSON
    def to_h
      {game: game, season: season, teams: teams, my_team_id: my_team_id, starting_slots: starting_slots,
       bench: bench, flex: flex, keepers: keepers, league_id: league_id, league_name: league_name,
       players: players.map(&:to_h), draft_order: draft_order, order_source: order_source, order_at: order_at}
    end

    # Writes the snapshot as JSON, creating folders.
    #
    # @param path [String] a file outside any git working tree
    # @return [String] +path+
    # @raise [InsideRepo] if +path+ is in a git working tree, since a snapshot can hold licensed data
    def save(path)
      dir = File.expand_path(File.dirname(path))
      raise InsideRepo, "a snapshot holds licensed data: keep it outside any git repo" if inside_repo?(dir)

      FileUtils.mkdir_p(dir)

      temp = "#{path}.tmp"
      File.write(temp, JSON.pretty_generate(to_h))
      File.rename(temp, path) # a crash mid-write leaves the old file whole, not half a new one
      path
    end

    # @param path [String]
    # @return [DraftSnapshot]
    # @raise [Errno::ENOENT] if there is no file
    # @raise [JSON::ParserError] if it isn't JSON
    def self.load(path)
      data = JSON.parse(File.read(path), symbolize_names: true)
      from_h(data)
    end

    # @param data [Hash] as {#to_h} returns, symbol keys
    # @return [DraftSnapshot]
    def self.from_h(data)
      new(game: data.fetch(:game), season: data.fetch(:season), teams: data.fetch(:teams),
        my_team_id: data[:my_team_id], starting_slots: data.fetch(:starting_slots).transform_keys(&:to_s),
        bench: data.fetch(:bench, 0), flex: (data[:flex] || {}).transform_keys(&:to_s),
        keepers: data.fetch(:keepers, []), league_id: data[:league_id], league_name: data[:league_name], players: data.fetch(:players).map { Player.new(**it) },
        draft_order: data[:draft_order], order_source: (data[:order_source] || :team_list), order_at: data[:order_at])
    end

    private

    def inside_repo?(dir)
      dir = File.dirname(dir) until Dir.exist?(dir)
      # Only a clean "not a work tree" answer is safe: git missing (nil) counts as inside.
      system("git", "-C", dir, "rev-parse", "--is-inside-work-tree", out: File::NULL, err: File::NULL) != false
    end
  end
end
