# frozen_string_literal: true

require "open3"

module RepoTools
  # What +script/late_gap_matched.rb+ is told through the environment, checked before anything is fetched:
  # +ROOM+ is exactly +real+ or +same+, and +OUT+ is an existing folder that is not inside any git working
  # tree (the output names teams by ID and must never be committed).
  class LateGapOptions
    # Raised for a bad setting.
    class Error < StandardError; end

    ROOMS = %w[real same].freeze

    # @return [String] +"real"+ or +"same"+
    attr_reader :room
    # @return [String] the folder the result is written to
    attr_reader :out

    # @param env [#[]] the environment
    # @raise [Error] for a missing or bad +ROOM+ or +OUT+
    # @return [LateGapOptions]
    def self.from_env(env)
      room = env["ROOM"]
      raise Error, "ROOM must be one of: #{ROOMS.join(", ")} (got #{room.inspect})" unless ROOMS.include?(room)

      out = env["OUT"].to_s
      raise Error, "OUT must name an existing folder outside any git repository" if out.empty? || !File.directory?(out)

      out = File.realpath(out)
      raise Error, "OUT (#{out}) is inside a git repository; the result must not be committed" if inside_git?(out)

      new(room, out)
    end

    # @param dir [String]
    # @return [Boolean] whether +dir+ is inside a git working tree
    def self.inside_git?(dir)
      stdout, _status = Open3.capture2("git", "-C", dir, "rev-parse", "--is-inside-work-tree", err: File::NULL)
      stdout.strip == "true"
    end

    # @param room [String]
    # @param out [String]
    def initialize(room, out)
      @room = room
      @out = out
    end

    # @return [String] where the result goes
    def path
      File.join(out, "cum_#{room}.json")
    end
  end
end
