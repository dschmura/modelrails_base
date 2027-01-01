require "rails_helper"

RSpec.describe "A policy version whose words a developer removed, as the docs say to", type: :request do
  def sign_in_agreed_operator
    sign_in_new_operator(code_of_conduct_accepted_at: Time.current)
  end

  def code_of_conduct
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(true)
    PolicyDocument.find("code_of_conduct")
  end

  # Published without asking anyone to agree again, so the operator still gets in.
  def publish(number, words:, **attributes)
    section = { "key" => first_section.key, "heading" => "First", "choice" => "own", "included" => true,
                "source" => "<p>#{words}</p>", "html" => "<p>#{words}</p>" }
    create(:policy_version, number: number, agreement_since: 1.day.ago, sections: [ section ], **attributes)
  end

  def documented_command
    File.read(Rails.root.join("app/docs/developer/operations.md"))[/```ruby\n\s*(PolicyVersion[^`]*update_all[^`]*)```/, 1]
  end

  it "keeps its row, its number and its time, and every page that reads it still opens" do
    sign_in_agreed_operator
    kept = { "deleted_after" => { "days" => 90, "before" => 30 } }
    document = code_of_conduct
    publish(2, words: "Older words")
    version = publish(3, words: "Private words", note: "Private note", facts: { "operator_contact" => "Private contact" }, settings: kept)
    publish(4, words: "Clean words", note: "Cleaned")

    instance_eval(documented_command)

    paths = [ policy_versions_path(document), policy_version_path(document, version), code_of_conduct_path, operations_policies_path,
      operations_policy_versions_path(document), operations_policy_version_path(document, version),
      new_operations_policy_version_path(document), new_operations_policy_version_path(document, from: 3) ]
    pages = paths.map { |path| [ get(path), response.body ] }
    expect(pages.map(&:first)).to all(eq(200))
    expect(pages.map(&:last).join).not_to include("Private")
    expect(version.reload).to have_attributes(number: 3, settings: kept, sections: [], facts: {})
    expect(DeletedRetention.days).to eq(90)
  end

  it "starts the editor from the standard wording" do
    document = code_of_conduct
    sign_in_agreed_operator
    publish(3, words: "Private words")
    instance_eval(documented_command)

    get new_operations_policy_version_path(document, from: 3)

    page = Capybara.string(response.body).find("main")
    expect(page).to have_css("h2", text: first_section.heading)
    expect(page).to have_css("input[type=radio][value=standard][checked]", count: described_sections.size)
  end
end
