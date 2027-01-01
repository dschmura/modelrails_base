require "rails_helper"

RSpec.describe "The preview of a policy", type: :view do
  def words(key, **values) = I18n.t("operations.policies.previews.create.#{key}", **values)

  def show(edit, version: nil)
    assign(:document, edit.document)
    assign(:edit, edit)
    assign(:version, version)
    Capybara.string(render(template: "operations/policies/previews/create"))
  end

  it "shows the words as people would read them, and says it is a preview" do
    edit = PolicyEdit.start(PolicyDocument.find("code_of_conduct"))
    edit.assign_attributes(sections_attributes: { first_section.key => { choice: "own", own_text: "<p>Be kind in {app_name}.</p>" } })

    page = show(edit, version: edit.to_version)

    expect(page).to have_css("h1", exact_text: edit.document.title)
    expect(page).to have_css("[role=note]", text: I18n.t("policy_documents.version.preview"))
    expect(page).to have_css("p", exact_text: "Be kind in #{I18n.t("application.name")}.")
    expect(view.content_for(:title)).to eq(words("title", title: edit.document.title))
  end

  it "lists the mistakes instead, and says where to fix them" do
    edit = PolicyEdit.start(PolicyDocument.find("code_of_conduct"))
    edit.assign_attributes(sections_attributes: { first_section.key => { choice: "own", own_text: "<p>{city}</p>" } })
    edit.validate

    page = show(edit)

    expect(page).to have_css("h1", exact_text: words("title", title: edit.document.title))
    alert = page.find("[role=alert]")
    expect(alert).to have_text(words("go_back"))
    expect(alert.all("li").map(&:text)).to eq(edit.errors.map(&:message))
    expect(alert).to have_no_link
    expect(page).to have_no_css("h2")
  end
end
