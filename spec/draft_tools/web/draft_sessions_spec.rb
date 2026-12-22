# frozen_string_literal: true

require "tmpdir"
require_relative "../../../lib/draft_tools/web"

RSpec.describe DraftTools::Web::DraftSessions, "#refresh" do
  def player(id, value)
    DraftTools::DraftSnapshot::Player.new(player_id: id, name: "P#{id}", slots: %w[C], projected_points: value, value: value)
  end

  def snapshot(players)
    DraftTools::DraftSnapshot.new(game: :hockey, season: 2027, league_id: 9, starting_slots: {"C" => 1},
      teams: [{id: 1, name: "A"}, {id: 2, name: "B"}], players: players)
  end

  # Builds whatever snapshots the test gives it, one per call; an Exception in the list is raised.
  let(:source) do
    Class.new do
      attr_accessor :queue, :gate

      def snapshot(*, **)
        gate&.pop
        item = queue.shift
        raise item if item.is_a?(Exception)

        item
      end

      def demo? = false
    end.new
  end
  let(:dir) { Dir.mktmpdir }
  let(:store) { DraftTools::Web::SnapshotStore.new(dir: dir) }
  let(:sessions) { described_class.new(store: store, reviews: source) }
  let(:league) { {league_id: 9, name: "L"} }
  let(:session) do
    source.queue = [snapshot([player(1, 90.0), player(2, 80.0), player(3, 70.0), player(4, 60.0)])]
    sessions.fetch(:hockey, league, 2027)
  end

  after { FileUtils.remove_entry(dir) }

  it "swaps in the new snapshot and replays the picks made so far" do
    sessions.pick(session, 1)
    sessions.pick(session, 2)
    source.queue = [snapshot([player(1, 95.0), player(2, 85.0), player(3, 75.0), player(5, 65.0)])]
    sessions.refresh(session, :hockey, league, 2027).join
    expect(session.draft.picks.map(&:player_id)).to eq([1, 2])
    expect(session.draft.player(5)).not_to be_nil
    expect(session.draft.player(1).value).to eq(95.0)
    expect(session.refreshing).to be(false)
    expect(session.notice).to be_nil
    expect(store.fetch(:hockey, 9, 2027).players.map(&:player_id)).to include(5)
  end

  it "keeps the picks up to the first one the new pool lacks, and says how many were lost" do
    sessions.pick(session, 1)
    sessions.pick(session, 4)
    source.queue = [snapshot([player(1, 90.0), player(2, 80.0)])]
    sessions.refresh(session, :hockey, league, 2027).join
    expect(session.draft.picks.map(&:player_id)).to eq([1])
    expect(session.notice).to include("1 saved pick no longer fit", "pick 2", "refreshed")
  end

  it "keeps the user's team choice" do
    sessions.choose_team(session, 2)
    source.queue = [snapshot([player(1, 90.0)])]
    sessions.refresh(session, :hockey, league, 2027).join
    expect(session.my_team_id).to eq(2)
  end

  it "leaves the old snapshot and draft alone when ESPN fails, and says why" do
    sessions.pick(session, 1)
    old = session.draft
    source.queue = [SportsIngest::AuthError.new("cookies rejected", source: :espn)]
    sessions.refresh(session, :hockey, league, 2027).join
    expect(session.draft).to equal(old)
    expect(session.refresh_error).to include("old data", "cookies rejected")
    expect(session.refreshing).to be(false)
  end

  it "does nothing while a refresh is already running" do
    session # opened before the gate closes
    source.gate = Queue.new
    source.queue = [snapshot([player(1, 90.0)])]
    thread = sessions.refresh(session, :hockey, league, 2027)
    expect(session.refreshing).to be(true)
    expect(sessions.refresh(session, :hockey, league, 2027)).to be_nil
    source.gate << :go
    thread.join
    expect(session.refreshing).to be(false)
  end

  it "keeps taking picks on the old snapshot while it runs" do
    session # opened before the gate closes
    source.gate = Queue.new
    source.queue = [snapshot([player(1, 90.0), player(2, 80.0)])]
    thread = sessions.refresh(session, :hockey, league, 2027)
    sessions.pick(session, 3)
    source.gate << :go
    thread.join
    expect(session.draft.picks.map(&:player_id)).to eq([]) # 3 isn't in the new pool: kept up to the first bad pick
    expect(session.notice).to include("no longer fit")
  end

  it "is unavailable in the demo and offline" do
    demo = described_class.new(store: nil, reviews: DraftTools::Web::DemoReviewSource.new)
    expect(demo.demo?).to be(true)
    expect(demo.refresh(nil, :hockey, league, 2027)).to be_nil
    offline = described_class.new(store: store, reviews: DraftTools::Web::OfflineReviews.new)
    expect(offline.offline?).to be(true)
    expect(offline.refresh(nil, :hockey, league, 2027)).to be_nil
  end
end
