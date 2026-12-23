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
      attr_accessor :queue, :gate, :order, :order_error
      attr_reader :last_options

      def draft_order(*, **)
        raise order_error if order_error

        order
      end

      def snapshot(*, **options)
        @last_options = options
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

  before { allow(sessions).to receive(:warn) } # the failure log line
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
    source.queue = [SportsIngest::AuthError.new("rejected https://espn.example/apis/leagues/9?x=1", source: :espn)]
    sessions.refresh(session, :hockey, league, 2027).join
    expect(session.draft).to equal(old)
    expect(session.refresh_error).to include("old data", "cookies")
    expect(session.refresh_error).not_to include("https://", "leagues/9")
    expect(session.refreshing).to be(false)
  end

  it "reads ESPN fresh, past the gem's cache" do
    session
    source.queue = [snapshot([player(1, 90.0)])]
    sessions.refresh(session, :hockey, league, 2027).join
    expect(source.last_options).to include(fresh: true)
  end

  it "ends and says so when something other than a StandardError is raised" do
    session
    source.queue = [Exception.new("boom /Users/someone/secret")]
    thread = sessions.refresh(session, :hockey, league, 2027)
    thread.report_on_exception = false
    expect { thread.join }.to raise_error(Exception, /boom/) # an interrupt still stops the thread
    expect(session.refreshing).to be(false)
    expect(session.refresh_error).to include("old data", "log")
    expect(session.refresh_error).not_to include("/Users")
  end

  it "keeps the old snapshot and picks beside the saved files when picks are lost" do
    sessions.pick(session, 1)
    sessions.pick(session, 4)
    source.queue = [snapshot([player(1, 90.0)])]
    sessions.refresh(session, :hockey, league, 2027).join
    expect(Dir.glob(File.join(dir, "{snapshots,progress}", "*.replaced-*")).size).to eq(2)
    expect(session.notice).to include(".replaced-")
  end

  it "reuses the copy it already made when the same files are set aside again" do
    sessions.pick(session, 1)
    sessions.pick(session, 4)
    first = store.set_aside(:hockey, 9, 2027)
    expect(store.set_aside(:hockey, 9, 2027)).to eq(first)
    expect(Dir.glob(File.join(dir, "{snapshots,progress}", "*.replaced-*")).size).to eq(2)
  end

  it "ignores a saved team choice the snapshot does not have when a draft is opened" do
    session
    store.save_progress(:hockey, 9, 2027, picks: [], my_team_id: 99)
    reopened = described_class.new(store: store, reviews: source).fetch(:hockey, league, 2027)
    expect(reopened.my_team_id).to eq(session.draft.snapshot.my_team_id)
  end

  it "sets nothing aside when every pick still fits" do
    sessions.pick(session, 1)
    source.queue = [snapshot([player(1, 90.0)])]
    sessions.refresh(session, :hockey, league, 2027).join
    expect(Dir.glob(File.join(dir, "**", "*.replaced-*"))).to be_empty
  end

  it "clears a team choice the new snapshot no longer has, and says so" do
    sessions.choose_team(session, 2)
    other = DraftTools::DraftSnapshot.new(game: :hockey, season: 2027, league_id: 9, starting_slots: {"C" => 1},
      teams: [{id: 7, name: "X"}, {id: 8, name: "Y"}], players: [player(1, 90.0)])
    source.queue = [other]
    sessions.refresh(session, :hockey, league, 2027).join
    expect(session.my_team_id).to be_nil
    expect(session.notice).to include("choose it again")
  end

  it "says when the team order changed under picks already made" do
    sessions.pick(session, 1)
    reordered = DraftTools::DraftSnapshot.new(game: :hockey, season: 2027, league_id: 9, starting_slots: {"C" => 1},
      teams: [{id: 2, name: "B"}, {id: 1, name: "A"}], players: [player(1, 90.0)])
    source.queue = [reordered]
    sessions.refresh(session, :hockey, league, 2027).join
    expect(session.notice).to include("draft order changed")
  end

  it "reports a refreshed board whose progress could not be saved as refreshed, not as failed" do
    sessions.pick(session, 1)
    source.queue = [snapshot([player(1, 95.0)])]
    allow(store).to receive(:save_progress).and_raise(Errno::ENOSPC)
    sessions.refresh(session, :hockey, league, 2027).join
    expect(session.refresh_error).to be_nil
    expect(session.draft.player(1).value).to eq(95.0)
    expect(session.notice).to include("could not be saved")
  end

  it "forgets an old refresh error when the draft is started over" do
    session
    source.queue = [SportsIngest::Error.new("down", source: :espn)]
    sessions.refresh(session, :hockey, league, 2027).join
    expect(session.refresh_error).not_to be_nil
    sessions.reset(session)
    expect(session.refresh_error).to be_nil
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

  describe "the draft order" do
    def espn_order(ids)
      DraftTools::DraftOrder::Result.new(team_ids: ids)
    end

    it "applies the order ESPN has now, keeps the picks, and says the order changed" do
      sessions.pick(session, 1)
      source.order = espn_order([2, 1])
      sessions.refresh_order(session, :hockey, league, 2027)
      expect(session.draft.snapshot.order).to eq([2, 1])
      expect(session.draft.snapshot.order_source).to eq(:espn)
      expect(session.draft.picks.map(&:player_id)).to eq([1])
      expect(session.draft.picks.first.team_id).to eq(2)
      expect(session.notice).to include("draft order changed")
      expect(store.fetch(:hockey, 9, 2027).order).to eq([2, 1]) # saved, so a restart keeps it
    end

    it "says so, and changes nothing, when ESPN has no order yet" do
      session
      source.order = nil
      expect { sessions.refresh_order(session, :hockey, league, 2027) }.to raise_error(ArgumentError, /no draft order/)
      expect(session.draft.snapshot.order_source).to eq(:team_list)
    end

    it "names only the kind of failure when ESPN can't be read" do
      session
      source.order_error = SportsIngest::AuthError.new("rejected https://espn.example/leagues/9", source: :espn)
      error = (sessions.refresh_order(session, :hockey, league, 2027) rescue $!)
      expect(error).to be_a(ArgumentError)
      expect(error.message).to include("cookies")
      expect(error.message).not_to include("https://")
    end

    it "randomizes the order for a mock, before any pick" do
      session
      orders = 30.times.map do
        sessions.randomize_order(session)
        session.draft.snapshot.order
      end
      expect(orders.map(&:sort).uniq).to eq([[1, 2]])
      expect(orders.uniq.size).to be > 1
      expect(session.draft.snapshot.order_source).to eq(:randomized)
    end

    it "refuses to randomize once picks are made" do
      sessions.pick(session, 1)
      expect { sessions.randomize_order(session) }.to raise_error(ArgumentError, /Start over/)
    end

    def read_snapshot(status, order: nil, at: Time.now)
      stamp = at.utc.iso8601
      snapshot([player(1, 95.0)]).with_order_state(draft_order: order, order_source: order ? :espn : :team_list, order_at: (stamp if order),
        espn_order: order, order_read: status, order_read_at: stamp)
    end

    it "keeps an order read from ESPN through a data refresh in which ESPN had none, and says so" do
      session
      source.order = espn_order([2, 1])
      sessions.refresh_order(session, :hockey, league, 2027)
      source.queue = [read_snapshot(:none)]
      sessions.refresh(session, :hockey, league, 2027).join
      expect(session.draft.snapshot.order).to eq([2, 1])
      expect(session.draft.snapshot.order_source).to eq(:espn)
      expect(session.notice).to include("ESPN had no draft order this time", "kept the ESPN order")
    end

    it "records a Refresh order that found nothing or failed, so an older board's banner stops saying it was never asked" do
      session
      source.order = nil
      expect { sessions.refresh_order(session, :hockey, league, 2027) }.to raise_error(ArgumentError)
      expect(session.draft.snapshot.order_read).to eq(:none)
      source.order_error = SportsIngest::AuthError.new("no", source: :espn)
      expect { sessions.refresh_order(session, :hockey, league, 2027) }.to raise_error(ArgumentError)
      expect(session.draft.snapshot.order_read).to eq(:failed)
      expect(session.draft.snapshot.order_source).to eq(:team_list)
    end

    it "leaves the read time of a held ESPN order alone when a later Refresh order fails or finds none" do
      session
      source.order = espn_order([2, 1])
      sessions.refresh_order(session, :hockey, league, 2027)
      held = session.draft.snapshot.order_read_at
      source.order = nil
      expect { sessions.refresh_order(session, :hockey, league, 2027) }.to raise_error(ArgumentError)
      source.order_error = SportsIngest::AuthError.new("no", source: :espn)
      expect { sessions.refresh_order(session, :hockey, league, 2027) }.to raise_error(ArgumentError)
      expect([session.draft.snapshot.order_read, session.draft.snapshot.order_read_at]).to eq([:ok, held])
      source.order_error = nil
      source.queue = [read_snapshot(:ok, order: [1, 2], at: Time.parse(held) + 5)] # a newer order from Refresh data is kept
      sessions.refresh(session, :hockey, league, 2027).join
      expect(session.draft.snapshot.order).to eq([1, 2])
    end

    it "says a failed order read was a failed read, not 'no order'" do
      session
      source.queue = [read_snapshot(:failed)]
      sessions.refresh(session, :hockey, league, 2027).join
      expect(session.notice).to include("couldn't be read from ESPN this time", "team list")
      expect(session.notice).not_to include("had no draft order")
    end

    it "keeps the newer order when a data refresh that began earlier finishes after Refresh order" do
      session
      began = Time.now - 60
      source.order = espn_order([2, 1])
      sessions.refresh_order(session, :hockey, league, 2027) # read now
      source.queue = [read_snapshot(:ok, order: [1, 2], at: began)] # the refresh read the order a minute ago
      sessions.refresh(session, :hockey, league, 2027).join
      expect(session.draft.snapshot.order).to eq([2, 1])
    end

    it "takes the order of a data refresh that read it after the one held" do
      session
      source.queue = [read_snapshot(:ok, order: [2, 1], at: Time.now + 60)]
      sessions.refresh(session, :hockey, league, 2027).join
      expect(session.draft.snapshot.order).to eq([2, 1])
      expect(session.draft.snapshot.order_source).to eq(:espn)
    end

    it "keeps ESPN's order beside a shuffle and brings it back with no network call" do
      session
      source.order = espn_order([2, 1])
      sessions.refresh_order(session, :hockey, league, 2027)
      sessions.randomize_order(session)
      expect(session.draft.snapshot.espn_order).to eq([2, 1])
      source.order_error = SportsIngest::HTTPError.new("down", source: :espn) # nothing may ask ESPN now
      sessions.restore_espn_order(session)
      expect(session.draft.snapshot.order).to eq([2, 1])
      expect(session.draft.snapshot.order_source).to eq(:espn)
    end

    it "has nothing to restore when ESPN never gave an order" do
      session
      expect { sessions.restore_espn_order(session) }.to raise_error(ArgumentError, /No ESPN order/)
    end

    it "says the shuffle stays in use when a refresh finds no ESPN order" do
      session
      sessions.randomize_order(session)
      source.queue = [read_snapshot(:none)]
      sessions.refresh(session, :hockey, league, 2027).join
      expect(session.notice).to include("shuffle stays in use")
      expect(session.notice).not_to include("team list")
    end

    it "keeps a newer order when a slower Refresh order finishes after a data refresh that read later" do
      session
      source.queue = [read_snapshot(:ok, order: [2, 1], at: Time.now + 60)]
      sessions.refresh(session, :hockey, league, 2027).join
      source.order = espn_order([1, 2])
      expect { sessions.refresh_order(session, :hockey, league, 2027) }.to raise_error(ArgumentError, /newer order/)
      expect(session.draft.snapshot.order).to eq([2, 1])
    end

    it "carries on when a saved snapshot's read time is missing" do
      session
      source.order = espn_order([2, 1])
      sessions.refresh_order(session, :hockey, league, 2027)
      session.draft = DraftTools::LiveDraft.new(session.draft.snapshot.with_order_state(order_read_at: nil))
      source.queue = [read_snapshot(:failed)]
      sessions.refresh(session, :hockey, league, 2027).join
      expect(session.refresh_error).to be_nil
      expect(session.draft.snapshot.order).to eq([2, 1])
    end

    it "keeps ESPN's order saved beside a shuffle across a data refresh" do
      session
      source.order = espn_order([2, 1])
      sessions.refresh_order(session, :hockey, league, 2027)
      sessions.randomize_order(session)
      shuffled = session.draft.snapshot.order
      source.queue = [read_snapshot(:none)]
      sessions.refresh(session, :hockey, league, 2027).join
      expect(session.draft.snapshot.order).to eq(shuffled)
      expect(session.draft.snapshot.espn_order).to eq([2, 1])
    end

    it "refuses an order for teams the board no longer has" do
      session
      source.order = espn_order([7, 8])
      expect { sessions.refresh_order(session, :hockey, league, 2027) }.to raise_error(ArgumentError, /teams changed/)
    end

    it "keeps a mock's randomized order through a data refresh" do
      session
      sessions.randomize_order(session)
      mine = session.draft.snapshot.order
      source.queue = [snapshot([player(1, 95.0)])]
      sessions.refresh(session, :hockey, league, 2027).join
      expect(session.draft.snapshot.order).to eq(mine)
      expect(session.draft.snapshot.order_source).to eq(:randomized)
    end
  end
end
