require "rails_helper"

# Runs the code "Check older pictures before you rely on the privacy page" gives, as it is written there.
RSpec.describe "The steps for an app with older pictures" do
  include ActiveJob::TestHelper
  include StoredFileFixtures

  def run_step(number, block: 0)
    section = Rails.root.join("app/docs/developer/files-upgrading.md").read.split("### Check older pictures before you rely on the privacy page\n").last
    step = section.split(/^#{number}\. /).last.split(/^#{number + 1}\. /).first
    eval(step.scan(/^ *```ruby\n(.*?)^ *```$/m).flatten.fetch(block), TOPLEVEL_BINDING.dup) # rubocop:disable Security/Eval
  end

  def move_originals = perform_enqueued_jobs(only: [ StoredFile::RehomeOriginalsJob, StoredFile::ProcessJob ]) { run_step(1) }

  def user_with_older_original(bytes = fixture_bytes("gps.jpg"))
    create(:user, :with_avatar).tap { |user| user.avatar_original.attach(io: StringIO.new(bytes), filename: "me.jpg", content_type: "image/jpeg") }
  end

  def take_the_cleaner_away = allow(StoredFile::Cleaning).to receive(:clean_image).and_raise(HotCell::TransientFailure, "down")

  def bring_the_cleaner_back = allow(StoredFile::Cleaning).to receive(:clean_image).and_call_original

  # A raw picture, as an app before this release kept it.
  def raw_picture(record, name)
    ActiveStorage::Blob.create_and_upload!(io: StringIO.new(fixture_bytes("gps.jpg")), filename: "gps.jpg").tap do |blob|
      ActiveStorage::Attachment.where(record:, name:).delete_all
      ActiveStorage::Attachment.insert!({ name:, record_type: record.class.polymorphic_name, record_id: record.id, blob_id: blob.id })
    end
  end

  def clean?(picture) = StoredFile::Cleaning.metadata_free?(picture.download, picture.content_type)

  it "moves an original, and counts none being prepared" do
    user = user_with_older_original

    move_originals

    expect(run_step(1, block: 1)).to eq(0)
    expect(user.reload.avatar_original).not_to be_attached
    expect(user.stored_files.sole.opened_original.read).to eq(fixture_bytes("gps.jpg"))
  end

  it "keeps an original a cleaner outage stopped, and moves it the next day" do
    user = user_with_older_original
    take_the_cleaner_away
    move_originals

    expect { run_step(2) }.to output("kept User #{user.id}: failed cleaner_unavailable\n").to_stdout
    expect(user.reload.avatar_original).to be_attached

    bring_the_cleaner_back
    travel(21.hours) { move_originals }
    expect(user.reload.avatar_original).not_to be_attached
    expect(user.stored_files.sole.opened_original.read).to eq(fixture_bytes("gps.jpg"))
  end

  it "keeps an original whose file is still being prepared" do
    user = user_with_older_original
    perform_enqueued_jobs(only: StoredFile::RehomeOriginalsJob, at: Time.current) { StoredFile::RehomeOriginalsJob.perform_now }

    expect(run_step(1, block: 1)).to eq(1)
    expect { run_step(2) }.to output("kept User #{user.id}: processing\n").to_stdout

    expect(user.reload.avatar_original).to be_attached
  end

  it "keeps an original that has no file, which the reported error explains" do
    user = user_with_older_original("words, not a picture")
    move_originals

    expect { run_step(2) }.to output("kept User #{user.id}: no stored file\n").to_stdout

    expect(user.reload.avatar_original).to be_attached
  end

  it "keeps an original that was never tried, because a newer picture failed" do
    user = user_with_older_original
    create(:stored_file, holder: user, workspace: nil, uploader: user, kind: "image", state: "failed", failure: "not_cleaned")
    move_originals

    expect { run_step(2) }.to output("kept User #{user.id}: newer picture failed\n").to_stdout

    expect(user.reload.avatar_original).to be_attached
  end

  it "moves an original whose file was not allowed, once it is released" do
    user = user_with_older_original
    file = create(:stored_file, holder: user, workspace: nil, uploader: user, kind: "image", state: "failed", failure: "not_allowed",
                                details: { "rehomed_from_blob_id" => user.avatar_original.blob.id })

    expect { run_step(2) }.to output("kept User #{user.id}: failed not_allowed\n").to_stdout
    file.release!
    move_originals

    expect(user.reload.avatar_original).not_to be_attached
    expect(user.stored_files.sole.state).to eq("ready")
  end

  it "removes an original that can never be cleaned, and keeps the picture people see" do
    user = user_with_older_original
    allow(StoredFile::Cleaning).to receive(:clean_image).and_raise(StoredFile::Cleaning::Refused.new(:not_cleaned))
    move_originals

    expect { run_step(2) }.not_to output.to_stdout

    expect(user.reload.avatar_original).not_to be_attached
    expect(user.avatar).to be_attached
  end

  it "cleans every picture people see, past one whose file is missing" do
    missing = create(:user)
    lost = raw_picture(missing, "avatar")
    lost.service.delete(lost.key)
    user, workspace = create(:user), create(:workspace)
    raw_picture(user, "avatar")
    raw_picture(workspace, "logo")

    expect { run_step(3) }.to output("User #{missing.id}: ActiveStorage::FileNotFoundError\n").to_stdout

    expect([ user.reload.avatar, workspace.reload.logo ].map { clean?(it) }).to eq([ true, true ])
  end

  it "keeps the picture someone chose during the run, as their only one" do
    first, second = create(:user), create(:user)
    [ first, second ].each { raw_picture(it, "avatar") }
    allow(StoredFile::Cleaning).to receive(:clean_image).and_wrap_original do |clean, *arguments|
      User.find(second.id).update!(avatar: { io: file_fixture("hotcell/sample.png").open, filename: "new.png" }) unless @chosen
      @chosen ||= User.find(second.id).avatar.blob
      clean.call(*arguments)
    end

    run_step(3)

    expect(ActiveStorage::Attachment.where(record: second, name: "avatar").count).to eq(1)
    expect(second.reload.avatar.download).to eq(@chosen.download)
  end

  it "moves an older project logo in two runs, and gives its original to nobody" do
    project = create(:project)
    raw = raw_picture(project, "logo")

    perform_enqueued_jobs(only: StoredFile::ProcessJob) { run_step(4) }
    expect(project.reload.logo).to be_attached
    run_step(4)

    logo = Project.find(project.id).logo_file
    expect(Project.find(project.id).logo).not_to be_attached
    expect(ActiveStorage::Blob.exists?(raw.id)).to be(false)
    expect(logo).to have_attributes(state: "ready", uploader: nil)
    expect(clean?(logo.file)).to be(true)
  end
end
