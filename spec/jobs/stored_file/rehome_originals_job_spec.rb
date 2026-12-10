require "rails_helper"

RSpec.describe StoredFile::RehomeOriginalsJob do
  include ActiveJob::TestHelper
  include StoredFileFixtures

  # An original kept as Active Storage kept it before stored files: GPS in its bytes, the crop in its blob's metadata.
  def attach_legacy_original(attached, crop: { "x" => 10, "y" => 20, "w" => 300, "h" => 300 })
    attached.attach(io: StringIO.new(fixture_bytes("gps.jpg")), filename: "original.jpg", content_type: "image/jpeg", metadata: { "crop" => crop })
    attached.blob
  end

  # What ProcessJob does to each file a pass made, so the next pass finds it ready.
  def clean_rehomed_originals = StoredFile.where(state: "processing").find_each { |stored_file| stored_file.process(stored_file.revision) }

  def cropper_address(model) = model.identity.cropper_url { |attachment| "attachment #{attachment.blob_id}" }

  it "re-homes a user's old avatar original onto a stored file they hold and uploaded, and keeps the attachment while it is processing" do
    user = create(:user)
    blob = attach_legacy_original(user.avatar_original)

    described_class.perform_now

    stored_file = user.stored_files.sole
    aggregate_failures do
      expect([ stored_file.holder, stored_file.uploader, stored_file.workspace, stored_file.kind, stored_file.state ]).to eq([ user, user, nil, "image", "processing" ])
      expect(stored_file.edits).to eq("crop" => { "x" => 10, "y" => 20, "w" => 300, "h" => 300 })
      expect(stored_file.details["rehomed_from_blob_id"]).to eq(blob.id)
      expect(stored_file.upload.blob.byte_size).to eq(blob.byte_size)
      expect(user.reload.avatar_original.blob).to eq(blob)
      expect(cropper_address(user)).to eq("attachment #{blob.id}")
      expect(StoredFile::ProcessJob).to have_been_enqueued.with(stored_file, stored_file.revision)
    end
  end

  it "purges the old avatar original once its stored file is ready, and the cropper then loads the cleaned copy from the files route" do
    user = create(:user)
    blob = attach_legacy_original(user.avatar_original)
    described_class.perform_now
    clean_rehomed_originals

    described_class.perform_now

    stored_file = user.stored_files.sole
    aggregate_failures do
      expect(stored_file.state).to eq("ready")
      expect(user.reload.avatar_original).not_to be_attached
      expect(ActiveStorage::Blob.exists?(blob.id)).to be(false)
      expect(cropper_address(user)).to eq(Rails.application.routes.url_helpers.stored_file_path(stored_file.signed_id(purpose: :stored_file)))
    end
  end

  it "re-homes a workspace's old logo original with no uploader, so its original is served to nobody, the workspace's owner included" do
    owner = create(:user)
    workspace = owner.workspaces.sole
    attach_legacy_original(workspace.logo_original)
    described_class.perform_now
    clean_rehomed_originals

    described_class.perform_now

    stored_file = workspace.stored_files.sole
    aggregate_failures do
      expect([ stored_file.holder, stored_file.uploader, stored_file.workspace, stored_file.state ]).to eq([ workspace, nil, workspace, "ready" ])
      expect(stored_file.original_for?(owner)).to be(false)
      expect(stored_file.visible_to?(owner)).to be(true)
      expect(workspace.reload.logo_original).not_to be_attached
    end
  end

  it "keeps the old original and its bytes for good when processing refuses its stored file, reports it, and does not pass again" do
    user = create(:user)
    blob = attach_legacy_original(user.avatar_original)
    described_class.perform_now
    stored_file = user.stored_files.sole
    stored_file.fail_unavailable!(stored_file.revision)
    clear_enqueued_jobs
    allow(Rails.error).to receive(:report)

    described_class.perform_now

    aggregate_failures do
      expect(user.reload.avatar_original.blob).to eq(blob)
      expect(ActiveStorage::Blob.service.exist?(blob.key)).to be(true)
      expect(Rails.error).to have_received(:report).with(described_class::NotRehomed, hash_including(context: { attachment_id: user.avatar_original.id }))
      expect(described_class).not_to have_been_enqueued
    end
  end

  it "leaves an old original whose bytes are a PDF, though named an image, and reports it" do
    owner = create(:user)
    workspace = owner.workspaces.sole
    workspace.logo_original.attach(io: StringIO.new(fixture_bytes("sample.pdf")), filename: "logo.png", content_type: "image/png", identify: false)
    allow(Rails.error).to receive(:report)

    described_class.perform_now

    aggregate_failures do
      expect(workspace.stored_files).to be_empty
      expect(workspace.reload.logo_original).to be_attached
      expect(Rails.error).to have_received(:report).with(described_class::NotRehomed, hash_including(context: { attachment_id: workspace.logo_original.id }))
    end
  end

  it "purges the old original of a user whose newer stored original is ready, making no second one and reporting nothing" do
    user = create(:user)
    held = ready_stored_file(holder: user, uploader: user)
    blob = attach_legacy_original(user.avatar_original)
    allow(Rails.error).to receive(:report)

    described_class.perform_now

    aggregate_failures do
      expect(user.stored_files.to_a).to eq([ held ])
      expect(user.reload.avatar_original).not_to be_attached
      expect(ActiveStorage::Blob.exists?(blob.id)).to be(false)
      expect(Rails.error).not_to have_received(:report)
    end
  end

  it "judges by the newest stored original, the one the cropper takes, so an older ready one does not purge the attachment" do
    user = create(:user)
    ready_stored_file(holder: user, uploader: user)
    create(:stored_file, holder: user, uploader: user, state: "processing")
    blob = attach_legacy_original(user.avatar_original)

    described_class.perform_now

    expect(user.reload.avatar_original.blob).to eq(blob)
  end

  it "keeps the old original of a workspace whose newer stored original is still processing, and passes again after a wait" do
    owner = create(:user)
    workspace = owner.workspaces.sole
    held = create(:stored_file, holder: workspace, uploader: owner, workspace:, state: "processing")
    blob = attach_legacy_original(workspace.logo_original)
    freeze_time

    described_class.perform_now

    aggregate_failures do
      expect(workspace.stored_files.to_a).to eq([ held ])
      expect(workspace.reload.logo_original.blob).to eq(blob)
      expect(described_class).to have_been_enqueued.with(no_args).at(described_class::PASS_WAIT.from_now).exactly(:once)
    end
  end

  it "reports an original whose bytes are gone and goes on to re-home the next" do
    lost = create(:user)
    lost_blob = attach_legacy_original(lost.avatar_original)
    ActiveStorage::Blob.service.delete(lost_blob.key)
    next_one = create(:user)
    attach_legacy_original(next_one.avatar_original)
    allow(Rails.error).to receive(:report)

    described_class.perform_now

    aggregate_failures do
      expect(Rails.error).to have_received(:report).with(ActiveStorage::FileNotFoundError, hash_including(context: { attachment_id: lost.avatar_original.id }))
      expect(lost.stored_files).to be_empty
      expect(next_one.stored_files.count).to eq(1)
    end
  end

  it "runs again from the start after a wait while a file is still processing" do
    attach_legacy_original(create(:user).avatar_original)
    freeze_time

    described_class.perform_now

    expect(described_class).to have_been_enqueued.with(no_args).at(described_class::PASS_WAIT.from_now).exactly(:once)
  end

  it "is safe to run again: a later run makes no second file and purges nothing more" do
    user = create(:user)
    attach_legacy_original(user.avatar_original)
    described_class.perform_now
    described_class.perform_now
    clean_rehomed_originals
    described_class.perform_now
    rehomed = user.stored_files.sole

    described_class.perform_now

    aggregate_failures do
      expect(user.stored_files.to_a).to eq([ rehomed ])
      expect(rehomed.reload.state).to eq("ready")
    end
  end

  it "resumes after its cursor, the last original it reached" do
    reached = create(:user)
    attach_legacy_original(reached.avatar_original)
    after = create(:user)
    attach_legacy_original(after.avatar_original)

    described_class.perform_now(reached.avatar_original.id)

    expect([ reached.stored_files.count, after.stored_files.count ]).to eq([ 0, 1 ])
  end

  it "enqueues itself again after a full batch, with the last original as the cursor and whether one is waiting, on the low queue" do
    stub_const("#{described_class}::BATCH_SIZE", 1)
    first = create(:user)
    attach_legacy_original(first.avatar_original)
    attach_legacy_original(create(:user).avatar_original)

    described_class.perform_now

    expect(described_class).to have_been_enqueued.on_queue("low").with(first.avatar_original.id, true).exactly(:once)
  end

  it "leaves no avatar or logo original from before stored files once it, its re-enqueues and the cleaning finish" do
    stub_const("#{described_class}::BATCH_SIZE", 1)
    2.times { attach_legacy_original(create(:user).avatar_original) }
    attach_legacy_original(create(:user).workspaces.sole.logo_original)
    before = described_class.legacy_originals_remaining

    perform_enqueued_jobs(only: [ described_class, StoredFile::ProcessJob ]) { described_class.perform_later }

    expect([ before, described_class.legacy_originals_remaining, StoredFile.where(state: "ready").count ]).to eq([ 3, 0, 3 ])
  end

  it "has nothing to do where no avatar or logo original is left from before stored files" do
    user = create(:user)
    user.avatar.attach(io: StringIO.new(fixture_bytes("gps.jpg")), filename: "avatar.jpg", content_type: "image/jpeg")

    described_class.perform_now

    aggregate_failures do
      expect(StoredFile.count).to eq(0)
      expect(described_class).not_to have_been_enqueued
    end
  end
end
