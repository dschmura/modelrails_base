require "rails_helper"

RSpec.describe PurgeDeletedRecordsJob do
  include ActiveJob::TestHelper
  include StoredFileFixtures
  include RetentionPromises

  def delete_long_ago(record) = record.tap { it.update_columns(discarded_at: 1.year.ago) }

  def document_with_file(project, **attributes)
    resource = create(:resource, project:, **attributes)
    [ resource, ready_stored_file(uploader: project.created_by, workspace: project.workspace, holder: resource.resourceable) ]
  end

  def deleted_at(time, factory = :project) = create(factory).tap { it.update_columns(discarded_at: time) }

  # Which of them are still there once the daily job has run that many days after each was deleted.
  def left_after(days, *records)
    records.select do |record|
      travel_to(record.discarded_at + days.days) { described_class.perform_now }
      record.class.exists?(record.id)
    end
  end

  def change = Time.utc(2027, 3, 1, 12)

  def set_retention(value) = stub_const("ENV", ENV.to_h.merge("DELETED_RETENTION_DAYS" => value))

  it "removes documents, projects and workspaces deleted over 30 days ago, and keeps the rest" do
    project = create(:project)
    gone = [ create(:resource, project:), create(:project, workspace: project.workspace), create(:workspace) ].each { delete_long_ago(it) }
    kept = [ create(:resource, project:), create(:project, workspace: project.workspace), create(:workspace) ]
    recent = [ create(:resource, project:), create(:project, workspace: project.workspace), create(:workspace) ].each { it.update_columns(discarded_at: 29.days.ago) }

    described_class.perform_now

    expect(gone.map { it.class.exists?(it.id) }).to all(be(false))
    expect((kept + recent).map { it.class.exists?(it.id) }).to all(be(true))
  end

  it "frees the bytes of a deleted project's documents, which were never deleted themselves" do
    project = create(:project)
    document_with_file(project)
    delete_long_ago(project)

    perform_enqueued_jobs { described_class.perform_now }

    expect(ActiveStorage::Blob.count).to eq(0)
    expect(project.workspace.storage_used).to eq(0)
  end

  it "empties a deleted workspace" do
    project = create(:project)
    document_with_file(project)
    workspace = project.workspace
    delete_long_ago(project)
    delete_long_ago(workspace)

    perform_enqueued_jobs { described_class.perform_now }

    expect([ Workspace.exists?(workspace.id), StoredFile.exists?(workspace_id: workspace.id), ActivityLog.exists?(workspace_id: workspace.id) ]).to all(be(false))
    expect(User.exists?(project.created_by_id)).to be(true)
  end

  it "keeps a copy made from a document that is gone, original and all" do
    project = create(:project)
    source, file = document_with_file(project)
    copy = file.copy_for(holder: create(:resource, project:).resourceable, workspace: project.workspace, by: project.created_by)
    perform_enqueued_jobs
    delete_long_ago(source)

    perform_enqueued_jobs { described_class.perform_now }

    expect(StoredFile.exists?(file.id)).to be(false)
    expect(copy.reload).to have_attributes(state: "ready", copied_from_id: nil)
    expect(copy.original.blob.download).to be_present
  end

  it "never touches a removed member, a client whose access ended, a removed passkey or a former operator" do
    records = [ create(:membership), create(:client_access), create(:webauthn_credential), Operatorship.grant!(user: create(:user)) ]
    records = records.map { it.is_a?(ApplicationRecord) ? it : Operatorship.last }.each { delete_long_ago(it) }

    described_class.perform_now

    expect(records.map { it.class.exists?(it.id) }).to all(be(true))
  end

  it "reports one it can't remove, and carries on" do
    stuck, other = Array.new(2) { delete_long_ago(create(:project)) }
    allow_any_instance_of(Project).to receive(:destroy!).and_wrap_original do |destroy|
      raise ActiveRecord::InvalidForeignKey, "a fork's own table" if destroy.receiver.id == stuck.id

      destroy.call
    end
    allow(Rails.error).to receive(:report)

    described_class.perform_now

    expect(Project.where(id: [ stuck.id, other.id ])).to contain_exactly(stuck)
    expect(Rails.error).to have_received(:report).with(an_instance_of(ActiveRecord::InvalidForeignKey), hash_including(handled: true, context: { record: "Project##{stuck.id}" })).once
  end

  it "removes nothing when told never" do
    project = delete_long_ago(create(:project))
    set_retention("never")

    described_class.perform_now

    expect(Project.exists?(project.id)).to be(true)
  end

  it "removes nothing when the setting can't be read, and reports it" do
    project = delete_long_ago(create(:project))
    set_retention("30d")
    allow(Rails.error).to receive(:report)

    described_class.perform_now

    expect(Project.exists?(project.id)).to be(true)
    expect(Rails.error).to have_received(:report).with(an_instance_of(DeletedRetention::Unreadable), hash_including(handled: true)).once
  end

  [ :resource, :project, :workspace ].each do |factory|
    it "keeps a #{factory} deleted the day before 90 days became 30 for its 90 days, and one deleted the day after for 30" do
      publish_retention_changes(90, [ 30, change ])
      before, after = [ change - 1.day, change + 1.day ].map { deleted_at(it, factory) }

      expect(left_after(30, after)).to eq([ after ])
      expect(left_after(31, after)).to be_empty
      expect(left_after(89, before)).to eq([ before ])
      expect(left_after(90, before)).to eq([ before ])
      expect(left_after(91, before)).to be_empty
    end
  end

  it "gives everything 90 days once 30 days became 90" do
    publish_retention_changes(30, [ 90, change ])
    records = [ change - 1.day, change + 1.day ].map { deleted_at(it) }

    expect(left_after(90, *records)).to eq(records)
    expect(left_after(91, *records)).to be_empty
  end

  it "never removes what was deleted under forever, and removes what came after in 30 days" do
    publish_retention_changes("forever", [ 30, change ])
    before, after = [ change - 1.day, change + 1.day ].map { deleted_at(it) }

    expect(left_after(31, after)).to be_empty
    expect(left_after(20_000, before)).to eq([ before ])
  end

  it "loses nothing when 90 days became 30 and then 90 again the same day" do
    publish_retention_changes(90, [ 30, change ], [ 90, change + 2.hours ])
    records = [ -1, 1, 3 ].map { deleted_at(change + it.hours) }

    expect(left_after(90, *records)).to eq(records)
    expect(left_after(91, *records)).to be_empty
  end

  it "remembers a longer time that came and went" do
    publish_retention_changes(30, [ 90, change ], [ 30, change + 10.days ], [ 60, change + 20.days ])
    ninety = [ -1, 5 ].map { deleted_at(change + it.days) }
    sixty = [ 15, 25 ].map { deleted_at(change + it.days) }

    expect(left_after(60, *sixty)).to eq(sixty)
    expect(left_after(61, *sixty)).to be_empty
    expect(left_after(90, *ninety)).to eq(ninety)
    expect(left_after(91, *ninety)).to be_empty
  end

  it "keeps a promise whose version a developer has removed" do
    publish_retention_changes(30, [ 30, change ], [ 90, change + 10.days ], [ 30, change + 20.days ])
    project = deleted_at(change + 15.days)
    PolicyVersion.where(number: 2).delete_all

    expect(left_after(90, project)).to eq([ project ])
    expect(left_after(91, project)).to be_empty
  end

  it "counts every one of several changes within a second, and the longer time at the moment of each" do
    tick = Rational(1, 1_000_000)
    publish_retention_changes(30, [ 90, change ], [ 60, change + tick ], [ 30, change + (2 * tick) ])
    ninety, sixty, thirty = [ 1, 2, 3 ].map { deleted_at(change + (it * tick)) }

    expect(left_after(31, thirty)).to be_empty
    expect(left_after(60, sixty)).to eq([ sixty ])
    expect(left_after(61, sixty)).to be_empty
    expect(left_after(90, ninety)).to eq([ ninety ])
  end

  it "keeps its promises across a change of the clocks, in the app's own zone" do
    Time.use_zone("America/New_York") do
      publish_retention_changes(90, [ 30, change ])
      before, after = [ change - 1.hour, change + 1.hour ].map { deleted_at(it) }

      expect(left_after(30, after)).to eq([ after ])
      expect(left_after(31, after)).to be_empty
      expect(left_after(90, before)).to eq([ before ])
      expect(left_after(91, before)).to be_empty
    end
  end

  it "saves what it hasn't reached when a longer time is published while it runs" do
    first, second = Array.new(2) { delete_long_ago(create(:project)) }
    allow_any_instance_of(Project).to receive(:destroy!).and_wrap_original do |destroy|
      destroy.call.tap { publish_retention("forever", before: 30, at: Time.current) }
    end

    described_class.perform_now

    expect(Project.where(id: [ first.id, second.id ])).to contain_exactly(second)
  end

  it "takes a document deleted earlier along with its project, even one promised longer" do
    publish_retention_changes("forever", [ 30, change ])
    project = deleted_at(change + 1.day)
    document = create(:resource, project:).tap { it.update_columns(discarded_at: change - 1.day) }

    expect(left_after(30, project)).to eq([ project ])
    expect(Resource.exists?(document.id)).to be(true)
    expect(left_after(31, project)).to be_empty
    expect(Resource.exists?(document.id)).to be(false)
  end

  it "keeps an earlier promise after the deploy setting is removed" do
    set_retention("")
    publish_retention_changes(90, [ 30, change ])
    project = deleted_at(change - 1.day)

    expect(left_after(90, project)).to eq([ project ])
  end

  it "removes nothing and reports nothing once forever is published, whatever the deploy setting says" do
    project = delete_long_ago(create(:project))
    set_retention("30d")
    publish_retention("forever", before: 30, at: 1.day.ago)
    allow(Rails.error).to receive(:report)

    described_class.perform_now

    expect(Project.exists?(project.id)).to be(true)
    expect(Rails.error).not_to have_received(:report)
  end

  it "removes nothing when a published time can't be read, and reports it" do
    project = delete_long_ago(create(:project))
    publish_retention("soon", before: 30, at: 2.years.ago)
    publish_retention(30, before: 30, at: 1.year.ago - 1.day)
    allow(Rails.error).to receive(:report)

    described_class.perform_now

    expect(Project.exists?(project.id)).to be(true)
    expect(Rails.error).to have_received(:report).with(an_instance_of(DeletedRetention::Unreadable), hash_including(handled: true)).once
  end
end
