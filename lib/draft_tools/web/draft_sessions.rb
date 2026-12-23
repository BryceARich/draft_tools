# frozen_string_literal: true

require "monitor"
require "time"

module DraftTools
  module Web
    # The drafts in progress on the live board, one per league and season (ADR 0007). Each is a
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
      #   @!attribute [r] notice
      #   @return [String, nil] something to tell the user, such as saved picks that could not be restored
      #   @!attribute [r] refreshing
      #   @return [Boolean] whether a data refresh is running
      #   @!attribute [r] refresh_error
      #   @return [String, nil] why the last refresh failed; the old snapshot is still in use
      #   @!attribute [r] updated_at
      #   @return [Time, nil] when the snapshot was last saved or refreshed
      Session = Struct.new(:draft, :my_team_id, :key, :notice, :refreshing, :refresh_error, :updated_at, keyword_init: true)

      # @param store [SnapshotStore]
      # @param reviews [#snapshot] builds a snapshot when none is saved ({ReviewSource}, {DemoReviewSource})
      def initialize(store:, reviews:)
        @store = store
        @reviews = reviews
        @sessions = {}
        # The server handles several requests at once, each on its own thread. Two arriving together (a
        # double-clicked Take) could both see a player as still available before either records the pick.
        # Every method that changes a draft runs inside +@lock.synchronize+, which lets one thread in at a
        # time and makes the others wait, so changes happen one after another. A Monitor, not a Mutex,
        # because {#fetch} can be reached from inside another locked call. Reads need no lock.
        @lock = Monitor.new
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
        @lock.synchronize { @sessions[key] ||= open_session(game, league, season, key) }
      end

      # @return [Boolean] whether this is the demo, which has no ESPN to refresh from
      def demo?
        @demo
      end

      # @return [Boolean] whether the server runs with no ESPN calls (+--offline+)
      def offline?
        @reviews.respond_to?(:offline?) && @reviews.offline?
      end

      # Rebuilds the league's snapshot from ESPN on a background thread, and when it is ready swaps it
      # in, replaying the picks made so far onto it (a pick that no longer fits ends the replay, and the
      # notice says how many were lost). Picks keep working on the old snapshot meanwhile. A failed
      # build leaves the old snapshot and draft untouched and sets {Session#refresh_error}. Does
      # nothing in the demo or offline, or while a refresh is already running.
      #
      # @param session [Session]
      # @param game [Symbol]
      # @param league [Hash] +:league_id+ and +:name+
      # @param season [Integer]
      # @return [Thread, nil] the running thread, or +nil+ when nothing was started
      def refresh(session, game, league, season)
        return if demo? || offline?

        @lock.synchronize do
          return if session.refreshing

          session.refreshing = true
          session.refresh_error = nil
        end
        Thread.new do
          snapshot = @reviews.snapshot(game, league[:league_id], season: season, league_name: league[:name], fresh: true)
          raise ArgumentError, "no draft" unless snapshot

          @lock.synchronize { swap_in(session, snapshot) }
        rescue Exception => e # rubocop:disable Lint/RescueException
          # Whatever went wrong, the refresh must end and say so; the page never shows the raw message (it can
          # hold the ESPN URL with the league ID, or local paths), only what kind of failure it was (ADR 0020).
          warn "draft_tools: refresh #{e.class}\n  #{Array(e.backtrace).first(5).join("\n  ")}"
          @lock.synchronize { session.refresh_error = "Refresh failed, so the board still has the old data. #{failure_reason(e)}" }
          raise unless e.is_a?(StandardError) # an interrupt still stops the thread, after it said so
        ensure
          @lock.synchronize { session.refreshing = false }
        end
      end

      # Re-reads the league's draft order from ESPN and applies it. The picks made so far are replayed in
      # the same order of players onto the new order, so the teams they belong to may change; the notice
      # says so. Unlike {#refresh} it reads only the draft settings, and waits for the answer.
      #
      # @param session [Session]
      # @param game [Symbol]
      # @param league [Hash] +:league_id+ and +:name+
      # @param season [Integer]
      # @return [void]
      # @raise [ArgumentError] in the demo or offline, when ESPN has no usable order, or when ESPN can't be read
      #   (the message names only the kind of failure)
      def refresh_order(session, game, league, season)
        raise ArgumentError, "There is no ESPN to read the order from here." if demo? || offline?

        team_ids = session.draft.snapshot.teams.map { it[:id] }
        asked = Time.now # the order is as of this moment, however long the answer takes
        order = @reviews.draft_order(game, league[:league_id], season: season, team_ids: team_ids)
        unless order
          record_order_read(session, :none, asked)
          raise ArgumentError, "ESPN has no draft order for this league yet, so the board keeps its current order."
        end

        @lock.synchronize do
          # a data refresh may have swapped in a different team list while ESPN was being read
          raise ArgumentError, "The league's teams changed while the order was read; try again." unless order.team_ids.sort == session.draft.snapshot.teams.map { it[:id] }.sort

          current = parse_time(session.draft.snapshot.order_read_at)
          raise ArgumentError, "A newer order was read from ESPN while this one was loading, so the board kept the newer one." if current && current > asked

          apply_order(session, order.team_ids, :espn, at: asked)
        end
      rescue SportsIngest::Error => e
        record_order_read(session, :failed, asked)
        raise ArgumentError, "Couldn't read the draft order. #{failure_reason(e)}"
      end

      # Puts the board back on the order ESPN last gave (kept beside a mock's shuffle), without asking ESPN, so it
      # works offline too.
      #
      # @param session [Session]
      # @return [void]
      # @raise [ArgumentError] if no ESPN order was saved with this board
      def restore_espn_order(session)
        @lock.synchronize { swap_in(session, session.draft.snapshot.with_espn_order, touch: false) }
      end

      # Shuffles the teams into a new draft order, for a mock or a dry run. Only before the first pick: a
      # shuffle under picks already made would move them to other teams.
      #
      # @param session [Session]
      # @return [void]
      # @raise [ArgumentError] once picks have been made
      def randomize_order(session)
        @lock.synchronize do
          raise ArgumentError, "Start over before randomizing: picks already made would move to other teams." if session.draft.picks.any?

          apply_order(session, session.draft.snapshot.teams.map { it[:id] }.shuffle, :randomized)
        end
      end

      # Picks a player for the team on the clock.
      #
      # @param session [Session]
      # @param player_id [Integer]
      # @return [void]
      # @raise [ArgumentError] as {LiveDraft#pick}
      def pick(session, player_id)
        @lock.synchronize do
          session.draft.pick(player_id)
          persist(session)
        end
      end

      # @param session [Session]
      # @return [void]
      def undo(session)
        @lock.synchronize do
          session.draft.undo
          persist(session)
        end
      end

      # Makes every other team's picks until the user's team is on the clock.
      #
      # @param session [Session]
      # @param strategy [Symbol] one of {LiveDraft::OPPONENT_STRATEGIES}
      # @return [void]
      # @raise [ArgumentError] for no team picked yet or an unknown strategy
      def auto(session, strategy)
        raise ArgumentError, "choose your team first" unless session.my_team_id

        @lock.synchronize do
          session.draft.auto_until_turn(team_id: session.my_team_id, strategy: strategy)
          persist(session)
        end
      end

      # @param session [Session]
      # @param team_id [Integer]
      # @return [void]
      # @raise [ArgumentError] for a team not in the league
      def choose_team(session, team_id)
        raise ArgumentError, "no such team" unless session.draft.snapshot.teams.any? { it[:id] == team_id }

        @lock.synchronize do
          session.my_team_id = team_id
          persist(session)
        end
      end

      # Starts the draft over.
      #
      # @param session [Session]
      # @return [void]
      def reset(session)
        @lock.synchronize do
          session.draft = LiveDraft.new(session.draft.snapshot)
          session.notice = nil
          session.refresh_error = nil
          persist(session)
        end
      end

      private

      def open_session(game, league, season, key)
        snapshot = @store.fetch(game, league[:league_id], season) unless @demo
        snapshot ||= build(game, league, season)
        return unless snapshot

        saved = @store.progress(game, league[:league_id], season) unless @demo
        draft = LiveDraft.new(snapshot)
        notice = restore(draft, Array(saved && saved[:picks])) ||
          (saved && saved[:damaged] && "The saved picks file couldn't be read, so the draft starts over. The old file was kept as #{saved[:damaged]}.")
        updated = @demo ? nil : (@store.modified_at(game, league[:league_id], season) || Time.now)
        team = saved && saved[:my_team_id]
        team = nil unless snapshot.teams.any? { it[:id] == team } # a saved choice the snapshot no longer has
        Session.new(draft: draft, my_team_id: team || snapshot.my_team_id, key: key, notice: notice,
          refreshing: false, updated_at: updated)
      end

      # Replaces the session's draft with one over +snapshot+, replaying the picks made so far.
      def swap_in(session, snapshot, touch: true)
        old = session.draft.snapshot
        snapshot, order_note = carry_order(old, snapshot) if touch
        picks = session.draft.picks.map(&:player_id)
        draft = LiveDraft.new(snapshot)
        lost = restore(draft, picks)
        notes = []
        if lost
          kept = @store&.set_aside(*session.key)
          notes << lost.sub("(it was rebuilt)", "(the data was refreshed)") +
            (kept ? " The old snapshot and picks were kept beside the saved files, ending in .#{kept}." : "")
        end
        notes << "The draft order changed, so the picks already made now follow the new order." if picks.any? && old.order != snapshot.order
        notes << order_note if order_note
        mine = session.my_team_id
        mine_gone = mine && snapshot.teams.none? { it[:id] == mine }
        notes << "Your team is no longer in the league's team list, so choose it again." if mine_gone
        @store.save(snapshot) unless @demo # the last step that can fail before the session changes
        session.my_team_id = snapshot.my_team_id if mine_gone
        session.notice = notes.empty? ? nil : notes.join(" ")
        session.draft = draft
        session.updated_at = Time.now if touch
        begin
          persist(session)
        rescue SystemCallError, IOError
          session.notice = [session.notice, "The board was refreshed, but its progress could not be saved."].compact.join(" ")
        end
      end

      def apply_order(session, team_ids, source, at: Time.now)
        swap_in(session, session.draft.snapshot.with_order(team_ids, source: source, at: at), touch: false)
      end

      # What a data refresh does with the draft order. The newest order ESPN gave wins, whether it came with
      # the refresh or from a Refresh order pressed while it ran; a refresh in which ESPN had none or couldn't be
      # read keeps the earlier one; a mock's shuffle stays in use, with ESPN's order kept beside it.
      #
      # @return [Array(DraftSnapshot, String, nil)] the snapshot to use, and what to tell the user about the order
      def carry_order(old, new)
        ids = new.teams.map { it[:id] }.sort
        older = old.espn_order if old.espn_order && old.espn_order.sort == ids
        old_at = parse_time(old.order_read_at) if older
        new_at = parse_time(new.order_read_at)
        keep_old = older && (new.order_read != :ok || (old_at && new_at && old_at > new_at))
        espn, read, read_at = keep_old ? [older, :ok, old.order_read_at] : [new.espn_order, new.order_read, new.order_read_at]
        active =
          if old.order_source == :randomized && old.order.sort == ids then [old.draft_order, :randomized, old.order_at]
          elsif espn then [espn, :espn, read_at]
          else [nil, :team_list, nil]
          end
        snapshot = new.with_order_state(draft_order: active[0], order_source: active[1], order_at: active[2],
          espn_order: espn, order_read: read, order_read_at: read_at)
        [snapshot, order_note(old, new, keep_old, older, snapshot.order_source)]
      end

      # Notes that ESPN was asked for the order and gave none, or couldn't be read, so the banner says why the
      # board is on the team list. The order and the picks don't change. Skipped if a newer read is held, or if an ESPN order is held (its read time must stay).
      def record_order_read(session, status, asked)
        @lock.synchronize do
          snapshot = session.draft.snapshot
          current = parse_time(snapshot.order_read_at)
          return if current && current > asked
          return if snapshot.espn_order # the time it holds is when that order was read; a failed ask must not replace it

          noted = snapshot.with_order_state(order_read: status, order_read_at: asked.utc.iso8601)
          session.draft = LiveDraft.new(noted).tap { restore(it, session.draft.picks.map(&:player_id)) }
          @store.save(noted) unless @demo
        end
      rescue SystemCallError, IOError
        nil # the note is a courtesy; the refusal below still reaches the user
      end

      def parse_time(text)
        Time.parse(text) if text
      rescue ArgumentError, TypeError
        nil
      end

      def order_note(old, new, keep_old, older, in_use)
        return unless %i[none failed].include?(new.order_read)

        why = (new.order_read == :none) ? "ESPN had no draft order this time" : "the draft order couldn't be read from ESPN this time"
        read = parse_time(old.order_read_at)
        kept = if in_use == :randomized
          " The mock's shuffle stays in use."
        elsif older && keep_old
          " The board kept the ESPN order#{" read #{read.localtime.strftime("%b %-d, %-l:%M %p")}" if read}."
        else
          " The board is using the league's team list."
        end
        "The data was refreshed, but #{why}, so the order was not refreshed.#{kept} Press Refresh order to try again."
      end

      # What kind of failure it was, in words that name no URL, path or ID.
      def failure_reason(error)
        case error
        when SportsIngest::AuthError then "ESPN didn't accept your cookies; they have probably expired."
        when SportsIngest::Error then "ESPN couldn't be reached, or sent something this app doesn't recognise."
        when ScoringRules::UnsupportedFormat, ValueBoard::PoolTooSmall then "ESPN's data for this league can't be used to build a board."
        else "Something unexpected went wrong; the server's log has the details."
        end
      end

      # Replays saved picks, stopping at the first one that no longer fits the snapshot (it was
      # rebuilt since). Keeps the picks that fit and says how many were lost.
      def restore(draft, picks)
        picks.each_with_index do |player_id, index|
          draft.pick(player_id)
        rescue ArgumentError
          return "#{picks.size - index} saved pick#{"s" if picks.size - index != 1} no longer fit the board (it was rebuilt), so the draft restarts from pick #{index + 1}."
        end
        nil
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
