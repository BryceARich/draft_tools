# frozen_string_literal: true

module DraftTools
  # A league's draft for one season, pick by pick, with how each player's season actually went
  # (ADR 0022 in +docs/adr/0022-draft-review-by-season.md+).
  #
  # It takes what +sports_ingest+ and {RescoreHistory} already return and joins them; it fetches
  # nothing, so specs and demo mode build one from plain data. The web app's review source builds it
  # from ESPN.
  #
  # @example
  #   review = DraftTools::DraftReview.new(draft: draft, teams: settings[:teams], seasons: rescored,
  #     players: {123 => {name: "A Skater", position: "C"}}, my_team_id: 4)
  #   review.rows.first.points # => 212.5
  class DraftReview
    # Games played below which a skater is flagged for missed time: C2-04's placeholder (ADR 0005).
    MISSED_GAMES = ValueBoard::MISSED_GAMES.fetch(:hockey)

    # The position ESPN's hockey player pool gives goalies.
    GOALIE = "G"

    # One pick in the review.
    #
    # @!attribute [r] overall_pick
    #   @return [Integer] from 1
    # @!attribute [r] round
    #   @return [Integer]
    # @!attribute [r] round_pick
    #   @return [Integer] the pick's place within its round
    # @!attribute [r] team_id
    #   @return [Integer] the fantasy team that made the pick
    # @!attribute [r] team_name
    #   @return [String] the team's name that season, or "Team <id>" when unknown
    # @!attribute [r] owners
    #   @return [Array<String>] the managers' display names
    # @!attribute [r] mine
    #   @return [Boolean] whether the user's own team made the pick
    # @!attribute [r] player_id
    #   @return [Integer] ESPN's player ID
    # @!attribute [r] player_name
    #   @return [String] or "ESPN player #<id>" when the pool can't name him
    # @!attribute [r] position
    #   @return [String, nil] such as "C" or "G"
    # @!attribute [r] points
    #   @return [Float, nil] the season's fantasy points; 0 when he has no line that season, +nil+
    #     when the player is unknown
    # @!attribute [r] games_played
    #   @return [Integer, nil] games played that season
    # @!attribute [r] keeper
    #   @return [Boolean] kept from the season before, not drafted
    # @!attribute [r] goalie_role
    #   @return [Symbol, nil] C2-04's role for a goalie (+:starter+, +:shared+, +:backup+), when known
    # @!attribute [r] missed_time
    #   @return [Boolean, nil] the missed-time flag; +nil+ when it can't be judged (a season in
    #     progress, or a goalie with no role)
    # @!attribute [r] role_up
    #   @return [Boolean] a goalie whose role rose from the season before (backup to shared or
    #     starter, shared to starter): the good-news counterpart of a dropped role
    Row = Struct.new(:overall_pick, :round, :round_pick, :team_id, :team_name, :owners, :mine, :player_id,
      :player_name, :position, :points, :games_played, :keeper, :goalie_role, :missed_time, :role_up,
      keyword_init: true)

    # Games played under which a player is flagged for missed time: hockey's placeholder as is, football's
    # scaled to the season's length (11 of a 16-game season, 12 of 17) (ADR 0025).
    #
    # @param game [Symbol] +:hockey+ or +:football+
    # @param season [Integer] start year, as {SeasonGames.for} takes it
    # @return [Integer]
    # @example
    #   DraftTools::DraftReview.missed_games_for(:football, 2019) # => 11
    def self.missed_games_for(game, season)
      threshold = ValueBoard::MISSED_GAMES.fetch(game)
      return threshold if game == :hockey

      (threshold * SeasonGames.for(game, season).to_f / SeasonGames::REFERENCE.fetch(game)).round
    end

    # Finds the user's own team from the SWID cookie, without the SWID ever leaving this method.
    #
    # @param teams [Array<#id, #owner_ids>] the season's fantasy teams, as
    #   +SportsIngest::ESPN::Read::Rosters#fetch+ returns them
    # @param swid [String, nil] the configured SWID (ESPN writes it in braces)
    # @return [Integer, nil] the team's ID, or +nil+ when no team (or no SWID) matches
    # @example
    #   DraftTools::DraftReview.my_team_id(rosters, "{ABC-123}") # => 4
    def self.my_team_id(teams, swid)
      key = normalize_swid(swid)
      return nil if key.empty?

      teams.find { |team| Array(team.owner_ids).any? { |owner| normalize_swid(owner) == key } }&.id
    end

    # @param value [String, nil]
    # @return [String] the SWID without braces or case
    def self.normalize_swid(value)
      value.to_s.strip.delete("{}").downcase
    end
    private_class_method :normalize_swid

    # @return [Integer, nil] the user's team, if found
    attr_reader :my_team_id

    # @return [Integer] games played below which a non-goalie is flagged for missed time
    attr_reader :missed_games

    # @param draft [#picks] a +SportsIngest::ESPN::Read::Draft+ (or anything with +picks+ of
    #   +DraftPick+s)
    # @param teams [Array<Hash>] the season's teams as +LeagueSettings#fetch+ gives them (+:id+,
    #   +:name+, +:owners+)
    # @param seasons [Array<RescoreHistory::Season>] the reviewed season's rescored lines
    # @param players [Hash{Integer => Hash}] ESPN player ID => +{name:, position:}+, for players the
    #   seasons may not cover
    # @param my_team_id [Integer, nil] the user's team, from {.my_team_id}
    # @param in_progress [Boolean] the season isn't over, so points are to date and nothing is flagged
    # @param goalie_roles [Hash{Integer => Hash}] ESPN player ID => +{role:, dropped:, rose:}+, from
    #   C2-04's goalie roles; a goalie missing here gets no role and no flag
    # @param missed_games [Integer] games played below which a player is flagged: {MISSED_GAMES} for
    #   hockey; football's is {ValueBoard::MISSED_GAMES} scaled to the season's length (ADR 0025)
    def initialize(draft:, teams:, seasons:, players: {}, my_team_id: nil, in_progress: false, goalie_roles: {},
      missed_games: MISSED_GAMES)
      @missed_games = missed_games
      @draft = draft
      @teams = teams.to_h { |team| [team[:id], team] }
      @seasons = seasons.to_h { |season| [season.player_id, season] }
      @players = players
      @my_team_id = my_team_id
      @in_progress = in_progress
      @goalie_roles = goalie_roles
    end

    # @return [Boolean] whether the season is still being played
    def in_progress?
      @in_progress
    end

    # @return [Boolean] whether ESPN says the draft finished; +false+ before a draft happens
    def drafted?
      @draft.respond_to?(:drafted) ? @draft.drafted == true : @draft.picks.any?
    end

    # Every pick in draft order, keepers in place.
    #
    # @param mine_only [Boolean] only the user's own picks
    # @return [Array<Row>]
    def rows(mine_only: false)
      all = @draft.picks.sort_by(&:overall_pick).map { |pick| row(pick) }
      mine_only ? all.select(&:mine) : all
    end

    private

    def row(pick)
      team = @teams[pick.team_id] || {}
      season = @seasons[pick.player_id]
      known = @players[pick.player_id] || {}
      position = known[:position]
      name = season&.full_name || known[:name]
      games = season ? season.games_played.to_i : (0 if name)
      role = @goalie_roles[pick.player_id] if position == GOALIE && !@in_progress
      Row.new(overall_pick: pick.overall_pick, round: pick.round, round_pick: pick.round_pick,
        team_id: pick.team_id, team_name: team[:name] || "Team #{pick.team_id}", owners: Array(team[:owners]),
        mine: !@my_team_id.nil? && pick.team_id == @my_team_id, player_id: pick.player_id,
        player_name: name || "ESPN player ##{pick.player_id}", position: position,
        points: season ? season.points : (0.0 if name), games_played: games, keeper: pick.keeper == true,
        goalie_role: role && role[:role], missed_time: missed_time(position, games, role),
        role_up: role ? role[:rose] == true : false)
    end

    def missed_time(position, games, role)
      return nil if @in_progress || games.nil?
      return (role ? role[:dropped] == true : nil) if position == GOALIE

      games < @missed_games
    end
  end
end
