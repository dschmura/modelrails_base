require "rails_helper"

RSpec.describe "A time the app can't read, repaired as the docs say to", type: :model do
  include RetentionPromises

  def guide = File.read(Rails.root.join("app/docs/developer/operations.md"))

  def heading = I18n.t("policy_documents.policy_edit.broken_version", number: 3, name: "Example")[/“(.+)”/, 1]

  def documented_repair
    guide[/^### #{Regexp.escape(heading)}\n(.+?)^## /m, 1][/```ruby\n\s*(PolicyVersion[^`]*update_all[^`]*)```/, 1]
  end

  it "can be read again, under the heading the editor's message names" do
    2.times { |index| create(:policy_version, policy: "privacy", number: index + 1) }
    publish_retention("soon", before: 30, at: 1.day.ago, policy: "privacy")
    expect(DeletedRetention.problem).to include("version 3 of privacy")

    instance_eval(documented_repair)

    expect(DeletedRetention.problem).to be_nil
    expect(DeletedRetention.in_force).to eq(90)
  end
end
