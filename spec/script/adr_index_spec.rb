# frozen_string_literal: true

require "tmpdir"
require_relative "../../script/lib/adr_index"

RSpec.describe RepoTools::AdrIndex do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  let(:index) { described_class.new(@dir) }
  let(:readme_path) { File.join(@dir, "README.md") }
  let(:row1) { "| [0001](0001-one.md) | Do one | Accepted |" }
  let(:row8) { "| [0008](0008-eight.md) | Do eight | Proposed |" }
  let(:row8b) { "| [0008](0008-http-client.md) | Add a client | Proposed |" }

  def adr(name, title, status)
    File.write(File.join(@dir, name), "# #{name[0, 4]}. #{title}\n\n- **Status:** #{status}\n- **Date:** 2026-12-20\n")
  end

  def readme(*rows)
    File.write(readme_path, ["# ADRs", "", "| # | Decision | Status |", "|---|---|---|", *rows, "", "Footer."].join("\n") + "\n")
  end

  before do
    adr("0000-template.md", "Title", "Proposed | Accepted")
    adr("0001-one.md", "Do one", "Accepted")
    adr("0008-eight.md", "Do eight", "Proposed")
  end

  describe "#write!" do
    it "rewrites only the table, sorted by file name, skipping the template" do
      adr("0008-http-client.md", "Add a client", "Proposed")
      readme(row8)

      expect(index.write!).to be(true)
      expect(File.read(readme_path)).to include("|---|---|---|\n#{row1}\n#{row8}\n#{row8b}\n\nFooter.\n")
      expect(index.write!).to be(false)
    end

    it "raises when README.md has no table" do
      File.write(readme_path, "# ADRs\n")
      expect { index.write! }.to raise_error(RepoTools::Error, /no index table/)
    end
  end

  describe "#stale? and #unindexed" do
    it "is not stale for a generated table" do
      readme(row1, row8)
      expect(index.stale?).to be(false)
      expect(index.unindexed).to eq([])
    end

    it "lists ADRs that have no row yet" do
      adr("0032-new.md", "Do new", "Proposed")
      readme(row1, row8)
      expect(index.stale?).to be(true)
      expect(index.unindexed.map(&:file)).to eq(["0032-new.md"])
    end

    it "is stale when a row's status is out of date" do
      readme(row1, row8.sub("Proposed", "Accepted"))
      expect(index.stale?).to be(true)
    end
  end

  it "raises when an ADR's heading doesn't match its file number" do
    File.write(File.join(@dir, "0009-bad.md"), "# 0007. Wrong\n\n- **Status:** Proposed\n")
    expect { index.entries }.to raise_error(RepoTools::Error, /0009-bad\.md: first line/)
  end

  it "raises on a .md file not named like an ADR" do
    File.write(File.join(@dir, "0040-Use_cache.md"), "# 0040. Use cache\n\n- **Status:** Proposed\n")
    expect { index.entries }.to raise_error(RepoTools::Error, /0040-Use_cache\.md/)
  end

  it "leaves README.md alone on a dry run" do
    readme(row8)
    expect(index.write!(dry_run: true)).to be(true)
    expect(index.stale?).to be(true)
  end

  it "raises when an ADR has no Status line" do
    File.write(File.join(@dir, "0009-bad.md"), "# 0009. No status\n")
    expect { index.entries }.to raise_error(RepoTools::Error, /no "- \*\*Status:\*\*/)
  end

  it "parses this repo's ADRs" do
    expect(described_class.new(File.expand_path("../../docs/adr", __dir__)).entries).not_to be_empty
  end
end
