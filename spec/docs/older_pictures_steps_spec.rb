require "rails_helper"

# Runs the code "Check older pictures before you rely on the privacy page" gives, as it is written there.
RSpec.describe "The steps for an app with older pictures" do
  include ActiveJob::TestHelper
  include StoredFileFixtures

  def step_text(number)
    section = Rails.root.join("app/docs/developer/files-upgrading.md").read.split("### Check older pictures before you rely on the privacy page\n").last
    section.split(/^#{number}\. /).last.split(/^#{number + 1}\. /).first
  end

  def run_step(number, block: 0)
    eval(step_text(number).scan(/^ *```ruby\n(.*?)^ *```$/m).flatten.fetch(block), TOPLEVEL_BINDING.dup) # rubocop:disable Security/Eval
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

  it "keeps an original whose file a setting or a switch failed, and moves it once that is put right and the file released" do
    user = user_with_older_original

    kept = %w[not_allowed file_type_turned_off source_unreadable].reject do |failure|
      file = create(:stored_file, holder: user, workspace: nil, uploader: user, kind: "image", state: "failed", failure:,
                                  details: { "rehomed_from_blob_id" => user.avatar_original.blob.id })
      expect { run_step(2) }.to output("kept User #{user.id}: failed #{failure}\n").to_stdout
      file.release!
      user.reload.avatar_original.attached?
    end
    move_originals

    expect(kept).to eq([])
    expect(user.reload.avatar_original).not_to be_attached
    expect(user.stored_files.sole.state).to eq("ready")
  end

  it "moves an original that was over a size limit, once the limit is raised and its file released" do
    user = user_with_older_original
    allow(StoredFile::Cleaning).to receive(:clean_image).and_raise(StoredFile::Cleaning::Refused.new(:too_large))
    move_originals
    allow(StoredFile::Cleaning).to receive(:clean_image).and_call_original
    travel(2.days) { move_originals }
    expect(user.reload.avatar_original).to be_attached

    user.stored_files.sole.release!
    move_originals

    expect(user.reload.avatar_original).not_to be_attached
    expect(user.stored_files.sole.state).to eq("ready")
    expect(step_text(2)).to include("raise the limit, call `release!` on those files, and go back to step 1")
  end

  it "removes an original that can never be cleaned, and keeps the picture people see" do
    users = %i[not_cleaned too_many_pixels too_large].map do |reason|
      allow(StoredFile::Cleaning).to receive(:clean_image).and_raise(StoredFile::Cleaning::Refused.new(reason))
      user_with_older_original.tap { move_originals }
    end

    expect { run_step(2) }.not_to output.to_stdout

    expect(users.map { [ it.reload.avatar_original.attached?, it.avatar.attached? ] }).to all(eq([ false, true ]))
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

  it "keeps a project logo a cleaner outage stopped, and moves it once its file is released and the cleaner is back" do
    project = create(:project)
    raw = raw_picture(project, "logo")
    take_the_cleaner_away
    perform_enqueued_jobs(only: StoredFile::ProcessJob) { run_step(4) }
    expect { run_step(4) }.to output("Project #{project.id}: failed cleaner_unavailable\n").to_stdout

    bring_the_cleaner_back
    project = Project.find(project.id)
    eval(step_text(4)[/`(project\.logo_file\.release!)`/, 1], binding) # rubocop:disable Security/Eval
    expect(Project.find(project.id).logo.blob).to eq(raw)
    perform_enqueued_jobs(only: StoredFile::ProcessJob) { run_step(4) }
    run_step(4)

    moved = Project.find(project.id)
    expect(moved.logo).not_to be_attached
    expect(moved.logo_file.state).to eq("ready")
    expect(moved.stored_files.count).to eq(1)
  end

  it "prints a project logo that is not an image, and leaves it until it is purged" do
    project = create(:project)
    words = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("words, not a picture"), filename: "logo.png", content_type: "image/png", identify: false)
    ActiveStorage::Attachment.insert!({ name: "logo", record_type: "Project", record_id: project.id, blob_id: words.id })

    expect { run_step(4) }.to output("Project #{project.id}: Project::NotAnImage\n").to_stdout

    expect(Project.find(project.id).logo).to be_attached
    expect(step_text(4)).to include("`Project::NotAnImage`")
  end
end
