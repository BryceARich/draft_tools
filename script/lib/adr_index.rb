# frozen_string_literal: true

require_relative "changelog"

module RepoTools
  # Builds the index table in docs/adr/README.md from the ADR files themselves (ADR 0032).
  #
  # PRs don't touch the table, so parallel PRs that each add an ADR don't conflict on it. It's
  # rewritten when the changelog is compiled, or on +main+ after merges. Ported from sports_ingest's
  # +rakelib/lib/adr_index.rb+; here a stale table is reported, never an error.
  class AdrIndex
    # An ADR file: a four-digit number (the issue number for new ADRs), a dash and a slug.
    FILE_NAME = /\A(\d{4})-[a-z0-9-]+\.md\z/

    TEMPLATE = "0000-template.md"
    HEADER = "| # | Decision | Status |"
    SEPARATOR = "|---|---|---|"

    # One ADR as the index shows it.
    Entry = Data.define(:number, :file, :title, :status) do
      # @return [String] the index table row for this ADR
      def row = "| [#{number}](#{file}) | #{title} | #{status} |"
    end

    # @param dir [String] the ADR directory, holding the ADR files and README.md
    def initialize(dir)
      @dir = dir
      @readme_path = File.join(dir, "README.md")
    end

    # @return [Array<Entry>] every ADR except the template, sorted by file name
    # @raise [RepoTools::Error] if a .md file isn't named NNNN-slug.md, or an ADR has no "# NNNN. Title"
    #   line matching its file name, or no Status line
    # @example
    #   RepoTools::AdrIndex.new("docs/adr").entries.first.row
    #   # => "| [0001](0001-scaffold-and-licensed-data-guard.md) | Mirror ... | Accepted |"
    def entries
      files = Dir.children(@dir).grep(/\.md\z/i).reject { |name| [TEMPLATE, "README.md"].include?(name) }
      misnamed = files.grep_v(FILE_NAME)
      raise Error, "not named NNNN-slug.md (lowercase, dashes): #{misnamed.sort.join(", ")}" if misnamed.any?

      files.sort.map { |name| parse(name) }
    end

    # @return [String] the generated table, header included, ending in a newline
    # @raise [RepoTools::Error] if an ADR doesn't parse
    def table
      [HEADER, SEPARATOR, *entries.map(&:row)].join("\n") + "\n"
    end

    # Replaces the table in README.md with {#table}.
    #
    # @param dry_run [Boolean] check everything but don't write
    # @return [Boolean] whether README.md changed (or would change)
    # @raise [RepoTools::Error] if README.md has no index table or an ADR doesn't parse
    def write!(dry_run: false)
      head, current, tail = split_readme
      generated = table
      return false if current == generated
      return true if dry_run

      File.write(@readme_path, "#{head}#{generated}#{tail}")
      true
    end

    # @return [Boolean] whether README.md's table differs from {#table}
    # @raise [RepoTools::Error] if README.md has no index table or an ADR doesn't parse
    def stale?
      split_readme[1] != table
    end

    # @return [Array<Entry>] ADRs that have no row in README.md yet
    # @raise [RepoTools::Error] if README.md has no index table or an ADR doesn't parse
    def unindexed
      rows = split_readme[1].lines(chomp: true).drop(2)
      entries.reject { |entry| rows.any? { |row| row.include?("](#{entry.file})") } }
    end

    private

    def parse(name)
      text = File.read(File.join(@dir, name), encoding: "UTF-8")
      number = name[FILE_NAME, 1]
      title = text[/\A# #{number}\. (.+)$/, 1]
      raise Error, "#{name}: first line must be \"# #{number}. Title\"" unless title

      status = text[/^- \*\*Status:\*\* (.+)$/, 1]
      raise Error, "#{name}: no \"- **Status:** ...\" line" unless status

      Entry.new(number: number, file: name, title: title.strip, status: status.strip)
    end

    # @return [Array(String, String, String)] README.md before the table, the table, and after it
    def split_readme
      readme = File.read(@readme_path, encoding: "UTF-8")
      start = readme.index(/^#{Regexp.escape(HEADER)}$/)
      raise Error, "#{@readme_path}: no index table starting with \"#{HEADER}\"" unless start

      lines = readme[start..].lines
      length = lines.take_while { |line| line.start_with?("|") }.sum(&:length)
      [readme[0...start], readme[start, length], readme[(start + length)..]]
    end
  end
end
