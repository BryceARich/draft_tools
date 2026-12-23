# frozen_string_literal: true

require "json"
require "fileutils"

module DraftTools
  module Web
    # Saved {DraftSnapshot}s and mock-draft progress in one folder outside the repo (ADR 0007), so the
    # live draft board works with the network off and survives a server restart. The folder is
    # +DRAFT_TOOLS_DIR+, else +~/.draft_tools+.
    #
    # @example
    #   store = DraftTools::Web::SnapshotStore.new
    #   store.save(snapshot)
    #   store.fetch(:hockey, 12_345, 2027).players.size
    class SnapshotStore
      # @return [String] the default folder
      def self.default_dir
        ENV.fetch("DRAFT_TOOLS_DIR") { File.join(Dir.home, ".draft_tools") }
      end

      # @param dir [String] where files live; created on first write
      def initialize(dir: self.class.default_dir)
        @dir = File.expand_path(dir)
      end

      # @param game [Symbol]
      # @param league_id [Integer]
      # @param season [Integer]
      # @return [DraftSnapshot, nil] the saved snapshot, or +nil+ if none
      def fetch(game, league_id, season)
        path = snapshot_path(game, league_id, season)
        DraftSnapshot.load(path) if File.exist?(path)
      end

      # Writes a snapshot ({DraftSnapshot#save} refuses a folder inside a git repo).
      #
      # @param snapshot [DraftSnapshot] one with a +league_id+
      # @return [String] the path
      # @raise [ArgumentError] if the snapshot has no league ID
      def save(snapshot)
        raise ArgumentError, "the snapshot has no league ID" unless snapshot.league_id

        snapshot.save(snapshot_path(snapshot.game, snapshot.league_id, snapshot.season))
      end

      # When a snapshot was last saved.
      #
      # @param game [Symbol]
      # @param league_id [Integer]
      # @param season [Integer]
      # @return [Time, nil] the file's modified time, or +nil+ if none is saved
      def modified_at(game, league_id, season)
        path = snapshot_path(game, league_id, season)
        File.mtime(path) if File.exist?(path)
      end

      # @param game [Symbol]
      # @return [Array<DraftSnapshot>] every saved snapshot for the game, newest season first
      def list(game)
        Dir.glob(File.join(@dir, "snapshots", "#{game}-*.json")).filter_map do |path|
          DraftSnapshot.load(path)
        rescue JSON::ParserError, KeyError
          nil
        end.sort_by { -it.season }
      end

      # Picks made so far in a mock or live draft, in order, as player IDs.
      #
      # @param game [Symbol]
      # @param league_id [Integer]
      # @param season [Integer]
      # @return [Hash] +{picks: [player_id, ...], my_team_id: Integer, nil}+; empty picks if none saved. A file
      #   that can't be read is set aside (renamed, not deleted) and comes back with +:damaged+, the new name.
      def progress(game, league_id, season)
        path = progress_path(game, league_id, season)
        return {picks: [], my_team_id: nil} unless File.exist?(path)

        data = JSON.parse(File.read(path), symbolize_names: true)
        raise JSON::ParserError, "not an object" unless data.is_a?(Hash)

        data
      rescue JSON::ParserError
        kept = "#{path}.damaged-#{Time.now.to_i}"
        File.rename(path, kept)
        {picks: [], my_team_id: nil, damaged: File.basename(kept)}
      end

      # Saves progress so a restart picks up where the draft was.
      #
      # @param game [Symbol]
      # @param league_id [Integer]
      # @param season [Integer]
      # @param picks [Array<Integer>] player IDs in pick order
      # @param my_team_id [Integer, nil]
      # @return [void]
      def save_progress(game, league_id, season, picks:, my_team_id:)
        path = progress_path(game, league_id, season)
        FileUtils.mkdir_p(File.dirname(path))
        temp = "#{path}.tmp"
        File.write(temp, JSON.generate(picks: picks, my_team_id: my_team_id))
        File.rename(temp, path) # a crash mid-write leaves the old file whole, not half a new one
      end

      # Copies the saved snapshot and progress aside (never deleted), before a refresh replaces them and
      # loses picks.
      #
      # @param game [Symbol]
      # @param league_id [Integer]
      # @param season [Integer]
      # @return [String, nil] the stamp added to the copies' names (+.replaced-<time>+), or +nil+ if there was nothing to copy
      def set_aside(game, league_id, season)
        existing = [snapshot_path(game, league_id, season), progress_path(game, league_id, season)].select { File.exist?(it) }
        return if existing.empty?

        # Repeated refreshes of the same files (say, saving keeps failing) reuse the copy already made.
        same = existing.map { |path| Dir.glob("#{path}.replaced-*").max_by { File.mtime(it) } }
        if same.none?(&:nil?) && existing.zip(same).all? { |path, copy| FileUtils.identical?(path, copy) }
          return same.first[/replaced-[^.]*\z/]
        end

        stamp = "replaced-#{Time.now.strftime("%Y%m%d-%H%M%S-%6N")}"
        stamp = stamp.succ while existing.any? { File.exist?("#{it}.#{stamp}") } # never overwrite an earlier copy
        existing.each { FileUtils.cp(it, "#{it}.#{stamp}") }
        stamp
      end

      private

      def snapshot_path(game, league_id, season)
        File.join(@dir, "snapshots", "#{game}-#{Integer(league_id)}-#{Integer(season)}.json")
      end

      def progress_path(game, league_id, season)
        File.join(@dir, "progress", "#{game}-#{Integer(league_id)}-#{Integer(season)}.json")
      end
    end

    # The leagues for +bin/server --offline+: only those with a saved snapshot, read from the folder with
    # no ESPN call. League IDs and names come from the snapshots.
    class OfflineLeagueSource < LeagueSource
      # @param store [SnapshotStore]
      def initialize(store: SnapshotStore.new)
        @store = store
        super(reader: nil)
      end

      # @param game [Symbol]
      # @param season [Integer] only leagues with a snapshot for this season are listed
      # @return [Array<Hash{Symbol => Object}>] +:league_id+, +:name+, +:size+
      def leagues(game, season:)
        @store.list(game).select { it.season == season }.uniq(&:league_id).map do |snap|
          {league_id: snap.league_id, name: snap.league_name || "League #{snap.league_id}", size: snap.teams.size}
        end
      end
    end

    # What +--offline+ answers to a draft review or backtest: nothing, since both read ESPN.
    class OfflineReviews
      # @raise [SportsIngest::NotFound] always
      def review(*, **)
        raise SportsIngest::NotFound.new("offline: no review without ESPN", source: :espn)
      end

      # @raise [SportsIngest::NotFound] always
      def backtest(*, **)
        raise SportsIngest::NotFound.new("offline: no backtest without ESPN", source: :espn)
      end

      # @return [nil] there is nothing to build a snapshot from
      def snapshot(*, **)
        nil
      end

      # @return [Boolean] false
      def demo?
        false
      end

      # @return [Boolean] true: there is no ESPN to read
      def offline?
        true
      end
    end
  end
end
