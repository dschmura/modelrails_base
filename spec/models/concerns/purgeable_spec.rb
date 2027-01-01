require "rails_helper"

RSpec.describe Purgeable do
  include RetentionPromises

  def workspace_of(record)
    case record
    when Workspace then record
    when Project then record.workspace
    else record.project.workspace
    end
  end

  def deleted(factory, ago) = create(factory).tap { it.update_columns(discarded_at: ago.ago) }

  it "is only for documents, projects and workspaces, never a membership, a client's access, a passkey or an operator" do
    Rails.application.eager_load!

    expect(ApplicationRecord.descendants.select { it.include?(described_class) }).to contain_exactly(Resource, Project, Workspace)
  end

  [ Resource, Project, Workspace ].each do |model|
    describe model.name do
      it "finds only what was deleted longer ago than promised" do
        factory = model.model_name.singular.to_sym
        old = deleted(factory, 31.days)
        deleted(factory, 29.days)
        create(factory)

        expect(model.purgeable).to contain_exactly(old)
      end

      it "destroys it" do
        record = deleted(model.model_name.singular.to_sym, 31.days)

        expect(record.purge!).to be(true)
        expect(model.exists?(record.id)).to be(false)
      end

      it "keeps one that a longer time, published after it was found, still protects" do
        record = deleted(model.model_name.singular.to_sym, 31.days)
        publish_retention(90, before: 30, at: 1.minute.ago)

        expect(record.purge!).to be(false)
        expect(model.exists?(record.id)).to be(true)
      end

      it "finds what every promise has run out for, in one query on the records" do
        factory = model.model_name.singular.to_sym
        _protected_still, over, later = [ 80, 91, 31 ].map { deleted(factory, it.days) }
        publish_retention(30, before: 90, at: 40.days.ago)
        statements = []
        record = ->(*, payload) { statements << payload[:sql] if payload[:sql].include?(%(FROM "#{model.table_name}")) }

        found = ActiveSupport::Notifications.subscribed(record, "sql.active_record") { model.purgeable.to_a }

        expect(found).to contain_exactly(over, later)
        expect(statements.size).to eq(1)
      end

      it "keeps one brought back after it was found" do
        record = deleted(model.model_name.singular.to_sym, 31.days)
        model.find(record.id).undiscard!

        expect(record.purge!).to be(false)
        expect(model.exists?(record.id)).to be(true)
      end

      it "keeps one whose workspace is locked" do
        record = deleted(model.model_name.singular.to_sym, 31.days)
        Workspace.find(workspace_of(record).id).suspend!

        expect(record.purge!).to be(false)
        expect(model.exists?(record.id)).to be(true)
      end

      it "answers false for one already gone" do
        record = deleted(model.model_name.singular.to_sym, 31.days)
        model.find(record.id).destroy!

        expect(record.purge!).to be(false)
      end
    end
  end

  it "keeps the workspace everyone signs up into, even one deleted before it became that" do
    workspace = deleted(:workspace, 31.days)
    allow_any_instance_of(Workspace).to receive(:home?).and_return(true)

    expect(workspace.purge!).to be(false)
  end

  it "takes a project's documents each in a write of its own, so the first stays gone when the second fails" do
    project = deleted(:project, 31.days)
    first, second = Array.new(2) { create(:resource, project:) }
    allow_any_instance_of(Resource).to receive(:destroy!).and_wrap_original do |destroy|
      raise ActiveRecord::RecordNotDestroyed if destroy.receiver.id == second.id

      destroy.call
    end

    expect { project.purge! }.to raise_error(ActiveRecord::RecordNotDestroyed)

    expect(Resource.where(project_id: project.id)).to contain_exactly(second)
    expect(Resource.exists?(first.id)).to be(false)
  end

  it "finds nothing when handed no promises" do
    deleted(:project, 1.year)

    expect(Project.purgeable([])).to be_empty
  end

  it "keeps to the records it is asked about" do
    project = deleted(:project, 31.days)
    deleted(:project, 31.days)

    expect(project.workspace.projects.purgeable).to contain_exactly(project)
  end

  it "reads the promises again once its transaction is open, past the copy a job keeps" do
    project = deleted(:project, 31.days)
    seen = []
    record = ->(*, payload) { seen << payload.values_at(:sql, :cached) }

    PolicyVersion.cache do
      DeletedRetention.promises
      ActiveSupport::Notifications.subscribed(record, "sql.active_record") { project.purge! }
    end

    opened = seen.index { |sql, _cached| sql.start_with?("SAVEPOINT") }
    expect(seen[opened + 1]).to match([ /\ASELECT .*FROM "policy_versions"/, be_falsey ])
    expect(seen[opened + 2].first).to match(/\ASELECT .*FROM "projects"/)
  end

  it "keeps the documents it hasn't reached when a longer time is published halfway" do
    project = deleted(:project, 31.days)
    first, second = Array.new(2) { create(:resource, project:) }
    allow_any_instance_of(Resource).to receive(:destroy!).and_wrap_original do |destroy|
      destroy.call.tap { publish_retention(90, before: 30, at: Time.current) }
    end

    expect(project.purge!).to be(false)

    expect([ first, second, project ].map { it.class.exists?(it.id) }).to eq([ false, true, true ])
  end

  it "keeps the documents of a project brought back after it was found" do
    project = deleted(:project, 31.days)
    resource = create(:resource, project:)
    Project.find(project.id).undiscard!

    project.purge!

    expect(Resource.exists?(resource.id)).to be(true)
  end

  describe "what is kept forever" do
    def kept_forever(*records) = Project.kept_forever.where(id: records.map(&:id))

    it "is nothing while every time was a number of days" do
      project = deleted(:project, 10.days)
      publish_retention(30, before: 90, at: 1.day.ago)

      expect(kept_forever(project)).to be_empty
    end

    it "is everything deleted while forever is in force, and nothing that isn't deleted" do
      project = deleted(:project, 10.days)
      publish_retention("forever", before: 30, at: 1.day.ago)

      expect(kept_forever(project, create(:project))).to contain_exactly(project)
    end

    it "is what was deleted before forever last ended, and agrees with what is never due" do
      publish_retention("forever", before: 30, at: 30.days.ago)
      publish_retention(30, before: "forever", at: 20.days.ago)
      publish_retention(7, before: 30, at: 5.days.ago)
      projects = [ 40, 25, 19, 1 ].map { deleted(:project, it.days) }

      found = kept_forever(*projects)

      expect(found).to match_array(projects.first(2))
      travel_to(200.years.from_now) { expect(Project.purgeable).to match_array(projects.last(2)) }
    end

    describe "once what is deleted along with something else is left out" do
      def forever_until(ago)
        publish_retention("forever", before: 30, at: 60.days.ago)
        publish_retention(30, before: "forever", at: ago.ago)
      end

      def counted = [ Workspace, Project, Resource ].to_h { [ it, it.kept_forever_on_their_own.to_a ] }

      it "has each thing deleted by itself, in a parent that stays too" do
        forever_until(1.day)
        workspace = deleted(:workspace, 10.days)
        earlier = create(:project, workspace: create(:workspace)).tap { it.update_columns(discarded_at: 20.days.ago) }
        document = create(:resource, project: earlier).tap { it.update_columns(discarded_at: 25.days.ago) }
        loose = deleted(:resource, 5.days)

        expect(counted).to match(Workspace => [ workspace ], Project => [ earlier ], Resource => contain_exactly(document, loose))
      end

      it "has a workspace, not the projects deleted with it, but one deleted earlier" do
        forever_until(1.day)
        workspace = create(:workspace)
        together, before = create_list(:project, 2, workspace: workspace)
        travel_to(20.days.ago) { before.discard! }
        travel_to(10.days.ago) { workspace.reload.discard! }

        expect(together.reload.discarded_at).to eq(workspace.reload.discarded_at)
        expect(counted).to eq(Workspace => [ workspace ], Project => [ before ], Resource => [])
      end

      it "has nothing that goes with a parent deleted since" do
        forever_until(50.days)
        document, in_workspace = Array.new(2) { deleted(:resource, 55.days) }
        document.project.update_columns(discarded_at: 40.days.ago)
        in_workspace.project.update_columns(discarded_at: 55.days.ago)
        in_workspace.project.workspace.update_columns(discarded_at: 40.days.ago)
        expect(Resource.kept_forever).to contain_exactly(document, in_workspace)

        expect(counted.values.flatten).to be_empty
        PurgeDeletedRecordsJob.perform_now
        expect(Resource.where(id: [ document.id, in_workspace.id ])).to be_empty
      end
    end
  end
end
