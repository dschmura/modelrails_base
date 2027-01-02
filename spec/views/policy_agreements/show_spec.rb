require "rails_helper"

RSpec.describe "policy_agreements/show", type: :view do
  def show(changed: nil, **messages)
    version = create(:policy_version, note: "Clearer words")
    messages.each { |type, message| flash[type] = message }
    assign(:versions, [ version ])
    assign(:changed, [ version ]) if changed
    Capybara.string(render(template: "policy_agreements/show"))
  end

  def words_changed = I18n.t("policy_documents.agreement.changed")

  # What a screen reader calls the one thing that takes focus.
  def name_of_focused(page)
    page.find("[autofocus]")["aria-labelledby"].split.map { |id| page.find("##{id}").text.squish }
  end

  it "says everything there is to say in one group, so focus goes to one place" do
    page = show(changed: true, notice: "Signed in.", alert: "The invitation has expired.")

    expect(name_of_focused(page)).to eq([ "Signed in.", "The invitation has expired.", words_changed ])
    expect(page.find("[autofocus]")).to have_css("[role=note]", count: 3)
    expect(page).to have_css("[role=note]", count: 3)
  end

  it "shows a warning as one, and what went well as that" do
    page = show(notice: "Signed in.", alert: "The invitation has expired.")

    tones = page.all("[role=note]").map { |note| note[:class][/bg-(\w+)-surface/, 1] }
    expect(tones).to eq(%w[success warning])
  end

  it "shows each kind of message the app's toasts show" do
    kinds = Rails.application.config.toasts[:types].keys
    page = show(**kinds.index_with { |kind| "A message of the kind #{kind}." })

    expect(name_of_focused(page)).to match_array(kinds.map { |kind| "A message of the kind #{kind}." })
  end

  it "leaves out what isn't a message" do
    page = show(numbers_read: "3")

    expect(page).to have_no_css("[autofocus], [role=note]")
  end

  it "has nothing to focus on when there is nothing to say" do
    page = show(notice: "")

    expect(page).to have_no_css("[autofocus], [role=note], [role=group]")
  end

  it "shows a message as text, whatever is in it" do
    page = show(alert: "Ask <b>Ana</b>")

    expect(name_of_focused(page)).to eq([ "Ask <b>Ana</b>" ])
  end
end
