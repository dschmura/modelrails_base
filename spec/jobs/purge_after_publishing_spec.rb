require "rails_helper"

RSpec.describe PurgeDeletedRecordsJob, "after an operator publishes another time" do
  include PrivacyPolicyDocument

  def publish(time, by:)
    edit = PolicyEdit.start(PolicyDocument.find("privacy"))
    edit.sections_attributes = edit.sections.to_h { |section| [ section.key, { choice: "standard", digest: section.digest } ] }
    edit.assign_attributes(deleted_after: time.to_s, keep_forever: "1", note: "Changed")
    edit.publish(by: by) || raise(edit.errors.full_messages.to_sentence)
  end

  def start = Time.utc(2027, 3, 1, 12)

  def delete_project_at(time)
    project = create(:project)
    travel_to(time) { project.discard! }
    project.reload
  end

  def there_after?(days, project)
    travel_to(project.discarded_at + days.days) { described_class.perform_now }
    Project.exists?(project.id)
  end

  [ [ "90", 30, 90 ], [ "", 7, 30 ], [ "90", 91, 91 ] ].each do |deployed, published, kept|
    it "keeps what was deleted before #{deployed.presence || "the default"} became #{published} for #{kept} days" do
      add_privacy_policy
      deploy_keeping(deployed)
      project = delete_project_at(start)
      travel_to(start + 1.day) { publish(published, by: project.created_by) }
      deploy_keeping("1")

      expect(there_after?(kept, project)).to be(true)
      expect(there_after?(kept + 1, project)).to be(false)
    end
  end

  %w[never soon].each do |deployed|
    it "never removes what was deleted while the deploy setting was #{deployed}, and removes what came after" do
      add_privacy_policy
      deploy_keeping(deployed)
      before = delete_project_at(start)
      travel_to(start + 1.day) { publish(30, by: before.created_by) }
      after = delete_project_at(start + 2.days)
      deploy_keeping("")

      expect(there_after?(31, after)).to be(false)
      expect(there_after?(20_000, before)).to be(true)
    end
  end

  it "removes what was deleted before the time got shorter along with its project, when that is deleted after" do
    add_privacy_policy
    deploy_keeping("90")
    alone, taken_along = [ create(:resource), create(:resource) ]
    travel_to(start) { [ alone, taken_along ].each(&:discard!) }
    travel_to(start + 1.day) { publish(30, by: alone.project.created_by) }
    travel_to(start + 2.days) { taken_along.project.discard! }

    travel_to(start + 33.days) { described_class.perform_now }

    expect([ alone, taken_along ].map { Resource.exists?(it.id) }).to eq([ true, false ])
  end

  it "never removes anything sooner than the longest time that held since it was deleted, whatever is published" do
    add_privacy_policy
    random = Random.new(RSpec.configuration.seed)
    operator = create(:user)
    early, late = [], []

    8.times do
      PolicyVersion.delete_all
      deployed = [ "", "90", "never" ].sample(random:)
      deploy_keeping(deployed)
      times = [ { "" => 30, "90" => 90, "never" => "forever" }.fetch(deployed) ]
      project = nil
      deleted_during = random.rand(0..3)
      (0..3).each do |step|
        project = delete_project_at(start + (step * 2).days) if step == deleted_during
        next if step == 3

        times << [ 7, 30, 60, 90, "forever" ].sample(random:)
        travel_to(start + (step * 2).days + 1.day) { publish(times.last, by: operator) }
      end
      held = times.drop(deleted_during)
      kept = held.include?("forever") ? 20_000 : held.max

      early << [ times, deleted_during ] unless there_after?(kept, project)
      late << [ times, deleted_during ] if kept < 20_000 && there_after?(kept + 1, project)
    end

    expect([ early, late ]).to eq([ [], [] ])
  end
end
