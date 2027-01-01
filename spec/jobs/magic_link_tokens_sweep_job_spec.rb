require "rails_helper"

RSpec.describe MagicLinkTokensSweepJob, type: :job do
  def link_expired(time, **attributes)
    MagicLinkToken.create!(email: "ada@example.com", token_digest: SecureRandom.hex(32), expires_at: time, **attributes)
  end

  it "deletes links that expired over 30 days ago, used, replaced or never opened" do
    used = link_expired(31.days.ago, consumed_at: 31.days.ago)
    replaced = link_expired(31.days.ago, consumed_at: 31.days.ago, superseded_at: 31.days.ago)
    never_opened = link_expired(31.days.ago)

    described_class.perform_now

    expect(MagicLinkToken.where(id: [ used, replaced, never_opened ])).to be_empty
  end

  it "keeps links that still work and those that expired within the 30 days" do
    working = link_expired(10.minutes.from_now)
    used_recently = link_expired(29.days.ago, consumed_at: 29.days.ago)

    described_class.perform_now

    expect(MagicLinkToken.where(id: [ working, used_recently ]).count).to eq(2)
  end

  it "runs every day on the low queue" do
    schedule = YAML.safe_load(ERB.new(Rails.root.join("config/recurring.yml").read).result, aliases: true)

    entry = schedule.dig("production", "magic_link_tokens_sweep")

    expect(entry).to include("class" => "MagicLinkTokensSweepJob", "queue" => "low", "schedule" => "every day at 4:45am")
    expect(described_class.queue_name).to eq("low")
  end
end
