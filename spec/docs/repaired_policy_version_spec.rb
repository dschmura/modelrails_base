require "rails_helper"

RSpec.describe "A time the app can't read, repaired as the docs say to", type: :model do
  include RetentionPromises

  def guide = File.read(Rails.root.join("app/docs/developer/operations.md"))

  def heading = I18n.t("policy_documents.policy_edit.repair")[/“(.+)”/, 1]

  def documented_repair
    guide[/^### #{Regexp.escape(heading)}\n(.+?)^## /m, 1][/```ruby\n\s*(PolicyVersion[^`]*update_all[^`]*)```/, 1]
  end

  # One every 40 days, the last one 40 days ago. Some were taken out again afterwards.
  def publish_times(*times, removed: [])
    times.each_with_index do |days, index|
      publish_retention(days, before: [ 30, *times ][index], at: ((times.size - index) * 40).days.ago, policy: "privacy")
    end
    PolicyVersion.where(number: removed).delete_all
  end

  def break_version(number, *names)
    held = PolicyVersion.find_by!(number: number).settings["deleted_after"]
    PolicyVersion.where(number: number).update_all(settings: { "deleted_after" => held.merge(names.index_with("soon")) })
  end

  def readable_times(number)
    held = PolicyVersion.find_by(number: number)&.settings.to_h.fetch("deleted_after", {})
    held.select { |_, time| time == "forever" || time.is_a?(Integer) }
  end

  # Step 2: a value that can be read stays, then the version beside it, then forever.
  def repair_as_documented(number)
    days = readable_times(number)["days"] || readable_times(number + 1)["before"] || "forever"
    before = readable_times(number)["before"] || readable_times(number - 1)["days"] || "forever"
    instance_eval(documented_repair.sub("30", days.inspect).sub("90", before.inspect))
  end

  def deleted_projects = (1..20).map { |step| create(:project, discarded_at: (step * 11).days.ago) }

  def due = Project.where(DeletedRetention.due(Project.arel_table[:discarded_at])).pluck(:id)

  it "can be read again, under the heading the editor's message names" do
    publish_times(30, 90, 30, removed: [ 2 ])
    intact = PolicyVersion.find_by!(number: 3).settings
    break_version(3, "days")
    expect(DeletedRetention.problem).to include("version 3 of privacy")

    instance_eval(documented_repair)

    expect(DeletedRetention.problem).to be_nil
    expect(PolicyVersion.find_by!(number: 3).settings).to eq(intact)
  end

  it "is where the editor's message links to" do
    page, place = PolicyEdit::REPAIR_GUIDE.delete_prefix("/docs/").split("#")

    html = Markdowndocs::MarkdownRenderer.render(Rails.root.join("app/docs/#{page}.md").read)

    expect(Capybara.string(html)).to have_css("h3##{place}")
  end

  [
    { times: [ 30, 90, 30 ], removed: [ 2 ] }, { times: [ 30, 90, 30 ], removed: [] },
    { times: [ 30, 90, 30, 7 ], removed: [ 2 ] }, { times: [ 30, 90, "forever", 30, 7 ], removed: [ 2, 4 ] }
  ].each do |history|
    [ %w[days], %w[before], %w[days before] ].each do |broken|
      it "makes nothing due early after #{history[:times].join(", ")} without #{history[:removed]}, when #{broken.join(" and ")} broke" do
        publish_times(*history[:times], removed: history[:removed])
        deleted_projects
        due_as_promised = due
        break_version(3, *broken)

        repair_as_documented(3)

        expect(DeletedRetention.problem).to be_nil
        expect(due_as_promised).to be_present if history[:times].exclude?("forever")
        expect(due - due_as_promised).to be_empty
      end
    end
  end
end
