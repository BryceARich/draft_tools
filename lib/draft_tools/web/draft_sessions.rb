# frozen_string_literal: true

module DraftTools
  module Web
    # The drafts in progress on the live board, one per league and season (ADR 0046). Each is a
    # {LiveDraft} kept in memory and saved to the {SnapshotStore} after every change, so a restarted
    # server picks up where the draft was. A snapshot is built from ESPN the first time and saved;
    # after that the board never needs the network.
    class DraftSessions
      # One draft the board is showing.
      #
      # @!attribute [r] draft
      #   @return [LiveDraft]
      # @!attribute [r] my_team_id
      #   @return [Integer, nil] the team the user picks for
      Session = Struct.new(:draft, :my_team_id, :key, keyword_init: true)

      # @param store [SnapshotStore]
      # @param reviews [#snapshot] builds a snapshot when none is saved ({ReviewSource}, {DemoReviewSource})
      def initialize(store:, reviews:)
        @store = store
        @reviews = reviews
        @sessions = {}
        @demo = reviews.respond_to?(:demo?) && reviews.demo?
      end

      # The draft for a league, loaded from the saved snapshot, or built from ESPN and saved.
      #
      # @param game [Symbol]
      # @param league [Hash] +:league_id+ and +:name+
      # @param season [Integer]
      # @return [Session, nil] +nil+ if there is no snapshot and none can be built (offline)
      # @raise [SportsIngest::Error] reading ESPN
      # @raise [ScoringRules::UnsupportedFormat] for a categories league
      def fetch(game, league, season)
        key = [game, league[:league_id], season]
        @sessions[key] ||= open_session(game, league, season, key)
      end

      # Picks a player for the team on the clock.
      #
      # @param session [Session]
      # @param player_id [Integer]
      # @return [void]
      # @raise [ArgumentError] as {LiveDraft#pick}
      def pick(session, player_id)
        session.draft.pick(player_id)
        persist(session)
      end

      # @param session [Session]
      # @return [void]
      def undo(session)
        session.draft.undo
        persist(session)
      end

      # Makes every other team's picks until the user's team is on the clock.
      #
      # @param session [Session]
      # @param strategy [Symbol] one of {LiveDraft::OPPONENT_STRATEGIES}
      # @return [void]
      # @raise [ArgumentError] for no team picked yet or an unknown strategy
      def auto(session, strategy)
        raise ArgumentError, "choose your team first" unless session.my_team_id

        session.draft.auto_until_turn(team_id: session.my_team_id, strategy: strategy)
        persist(session)
      end

      # @param session [Session]
      # @param team_id [Integer]
      # @return [void]
      # @raise [ArgumentError] for a team not in the league
      def choose_team(session, team_id)
        raise ArgumentError, "no such team" unless session.draft.snapshot.teams.any? { it[:id] == team_id }

        session.my_team_id = team_id
        persist(session)
      end

      # Starts the draft over.
      #
      # @param session [Session]
      # @return [void]
      def reset(session)
        session.draft = LiveDraft.new(session.draft.snapshot)
        persist(session)
      end

      private

      def open_session(game, league, season, key)
        snapshot = @store.fetch(game, league[:league_id], season) unless @demo
        snapshot ||= build(game, league, season)
        return unless snapshot

        saved = @store.progress(game, league[:league_id], season) unless @demo
        draft = LiveDraft.new(snapshot)
        Array(saved && saved[:picks]).each { draft.pick(it) }
        Session.new(draft: draft, my_team_id: (saved && saved[:my_team_id]) || snapshot.my_team_id, key: key)
      rescue ArgumentError
        # A saved pick no longer fits the snapshot: start over rather than refuse to open.
        Session.new(draft: LiveDraft.new(snapshot), my_team_id: snapshot.my_team_id, key: key)
      end

      def build(game, league, season)
        snapshot = @reviews.snapshot(game, league[:league_id], season: season, league_name: league[:name])
        @store.save(snapshot) if snapshot && !@demo
        snapshot
      end

      def persist(session)
        return if @demo

        game, league_id, season = session.key
        @store.save_progress(game, league_id, season, picks: session.draft.picks.map(&:player_id),
          my_team_id: session.my_team_id)
      end
    end
  end
end
