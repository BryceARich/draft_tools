# frozen_string_literal: true

require "tmpdir"
require_relative "../../script/lib/late_gap_options"

RSpec.describe RepoTools::LateGapOptions do
  around do |example|
    Dir.mktmpdir { |dir| (@dir = dir) && example.run }
  end

  it "accepts the two rooms and a folder outside any repository" do
    options = described_class.from_env("ROOM" => "same", "OUT" => @dir)
    expect(options.room).to eq("same")
    expect(options.path).to eq(File.join(File.realpath(@dir), "cum_same.json"))
  end

  it "refuses a room that is not exactly real or same" do
    expect { described_class.from_env("ROOM" => "Same", "OUT" => @dir) }.to raise_error(described_class::Error, /ROOM must be/)
    expect { described_class.from_env("OUT" => @dir) }.to raise_error(described_class::Error, /ROOM must be/)
  end

  it "refuses a missing or nonexistent output folder" do
    expect { described_class.from_env("ROOM" => "real") }.to raise_error(described_class::Error, /OUT must name/)
    expect { described_class.from_env("ROOM" => "real", "OUT" => File.join(@dir, "nope")) }.to raise_error(described_class::Error, /OUT must name/)
  end

  it "refuses a folder inside a git repository" do
    system("git", "init", "-q", @dir)
    expect { described_class.from_env("ROOM" => "real", "OUT" => @dir) }.to raise_error(described_class::Error, /inside a git repository/)
  end
end
