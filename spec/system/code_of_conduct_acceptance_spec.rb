require "rails_helper"

RSpec.describe "Agreeing to the code of conduct", type: :system do
  it "refuses an unticked box accessibly, then lets the person in once it is ticked" do
    enable_code_of_conduct
    member = create(:user)
    sign_in_via_form(member)
    visit new_code_of_conduct_acceptance_path

    click_button I18n.t("code_of_conduct_acceptances.new.submit")

    expect(page).to have_css("[data-slot='error-summary']:focus")
    expect(ax_property("input[type=checkbox][name='code_of_conduct_agreement[agreed]']", "invalid")).to eq("true")
    expect(axe_clean_in_both_themes?).to be(true), axe_violations_in_both_themes.join("\n")

    check I18n.t("code_of_conduct_acceptances.new.label")
    expect(page).to have_checked_field(I18n.t("code_of_conduct_acceptances.new.label"))
    click_button I18n.t("code_of_conduct_acceptances.new.submit")

    expect(page).to have_text(I18n.t("code_of_conduct_acceptances.create.accepted"))
    expect(member.reload.accepted_code_of_conduct?).to be(true)
  end

  it "shows the public code accessibly" do
    enable_code_of_conduct

    visit code_of_conduct_path

    expect(page).to have_css("h1", text: I18n.t("code_of_conducts.show.title"))
    expect(axe_clean_in_both_themes?).to be(true), axe_violations_in_both_themes.join("\n")
  end
end
