require "rails_helper"
require_relative "../../db/migrate/20270101220000_take_invitee_names_and_notes_out_of_activity_logs"

RSpec.describe TakeInviteeNamesAndNotesOutOfActivityLogs do
  include MigrationRunner

  def log_row(changes:, trackable: create(:invitation), **metadata)
    ActivityLog.create!(action: "#{trackable.model_name.param_key}.updated", trackable:, created_at: 1.month.ago, updated_at: 1.month.ago,
                        metadata: { changes:, **metadata })
  end

  def stored(row) = ActivityLog.find(row.id)

  it "takes the name and the note out of an old invitation row and keeps the rest of it" do
    row = log_row(
      changes: { "status" => %w[pending accepted], "invitee_name" => [ "Ada", nil ], "note" => [ "See you \"soon\"", nil ] },
      source: "invite"
    )
    before = row.reload.attributes.except("metadata")

    run_up

    expect(stored(row).metadata).to eq("changes" => { "status" => %w[pending accepted] }, "source" => "invite")
    expect(stored(row).attributes.except("metadata")).to eq(before)
  end

  it "takes out either key when a row holds only one, and keeps a row with nothing else in it" do
    with_name = log_row(changes: { "invitee_name" => [ nil, "Ada" ], "role_id" => [ 1, 2 ] })
    with_note = log_row(changes: { "note" => [ nil, "Welcome" ] })

    run_up

    expect(stored(with_name).metadata).to eq("changes" => { "role_id" => [ 1, 2 ] })
    expect(stored(with_note).metadata).to eq("changes" => {})
  end

  it "leaves a row without them, and a row with no metadata, as they were" do
    newer = log_row(changes: { "status" => %w[pending revoked] })
    bare = log_row(changes: {}).tap { |row| ActivityLog.where(id: row.id).update_all(metadata: nil) }

    expect { run_up }.not_to(change { [ newer, bare ].map { stored(it).attributes } })
  end

  it "leaves the same keys alone in rows about anything else" do
    other = log_row(changes: { "note" => [ "old", "new" ] }, trackable: create(:project))

    expect { run_up }.not_to(change { stored(other).attributes })
  end

  it "reaches every row past the first batch, and changes nothing when run again" do
    stub_const("#{described_class}::BATCH_SIZE", 2)
    invitation = create(:invitation)
    rows = Array.new(5) { log_row(changes: { "note" => [ "Hello", nil ] }, trackable: invitation) }

    run_up

    expect(rows.map { stored(it).metadata }).to all(eq("changes" => {}))
    expect { run_up }.not_to(change { rows.map { stored(it).attributes } })
  end
end
