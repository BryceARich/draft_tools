# frozen_string_literal: true

require_relative "../../lib/draft_tools"

RSpec.describe DraftTools::DraftOrder do
  def payload(order, extra = {})
    {"settings" => {"draftSettings" => {"pickOrder" => order, "orderType" => "RANDOM", "date" => 1_800_000_000_000}.merge(extra)}}
  end

  it "reads the round-one order from the draft settings" do
    result = described_class.from_payload(payload([3, 1, 2]), team_ids: [1, 2, 3])
    expect(result.team_ids).to eq([3, 1, 2])
    expect(result.order_type).to eq("RANDOM")
    expect(result.draft_date).to eq(1_800_000_000_000)
  end

  it "has no order unless it lists every team once" do
    expect(described_class.from_payload(payload([3, 1]), team_ids: [1, 2, 3])).to be_nil
    expect(described_class.from_payload(payload([1, 1, 2]), team_ids: [1, 2, 3])).to be_nil
    expect(described_class.from_payload(payload([1, 2, 4]), team_ids: [1, 2, 3])).to be_nil
    expect(described_class.from_payload(payload([]), team_ids: [1, 2, 3])).to be_nil
  end

  it "has no order when the payload carries none" do
    expect(described_class.from_payload({}, team_ids: [1])).to be_nil
    expect(described_class.from_payload({"settings" => {}}, team_ids: [1])).to be_nil
    expect(described_class.from_payload(nil, team_ids: [1])).to be_nil
    expect(described_class.from_payload(payload("1,2"), team_ids: [1, 2])).to be_nil
  end

  it "asks ESPN for the settings view" do
    client = instance_double(SportsIngest::ESPN::Read::Client)
    allow(client).to receive(:league).with(9, season: 2027, views: ["mSettings"]).and_return(payload([2, 1]))
    expect(described_class.read(client, 9, season: 2027, team_ids: [1, 2]).team_ids).to eq([2, 1])
  end
end
