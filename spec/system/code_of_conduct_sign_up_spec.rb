require "rails_helper"

RSpec.describe "Agreeing to the code of conduct at sign-up", type: :system do
  before do
    allow(Rails.configuration.x.signup).to receive(:mode).and_return(:open)
    enable_code_of_conduct
  end

  it "refuses an unticked box accessibly, then creates the account once it is ticked" do
    token = MagicLinkToken.create_for_email("conduct-system@example.com")
    visit magic_link_callback_path(token: token)

    expect(ax_name("a[href='#{code_of_conduct_path}']")).to eq(I18n.t("code_of_conducts.agreement.link"))

    fill_in I18n.t("magic_link_callbacks.new_registration.first_name_label"), with: "Alice"
    fill_in I18n.t("magic_link_callbacks.new_registration.last_name_label"), with: "Wonderland"
    click_button I18n.t("magic_link_callbacks.new_registration.submit")

    expect(page).to have_css("[data-slot='error-summary']:focus")
    expect(page).to have_css("[data-slot='error-summary']",
                             text: I18n.t("activerecord.errors.models.user.attributes.code_of_conduct.accepted"))
    expect(ax_property("input[name='user[code_of_conduct]'][type=checkbox]", "invalid")).to eq("true")
    expect(axe_clean_in_both_themes?).to be(true), axe_violations_in_both_themes.join("\n")

    check I18n.t("code_of_conducts.agreement.label")
    expect(page).to have_checked_field(I18n.t("code_of_conducts.agreement.label"))
    click_button I18n.t("magic_link_callbacks.new_registration.submit")

    expect(page).to have_text(I18n.t("magic_link_callbacks.create.registered"))
    expect(User.find_by(email_address: "conduct-system@example.com").code_of_conduct_acceptances.count).to eq(1)
  end

  it "shows the code itself, readable before signing in" do
    visit code_of_conduct_path

    expect(page).to have_css("h1", text: I18n.t("code_of_conducts.show.title"))
    expect(axe_clean_in_both_themes?).to be(true), axe_violations_in_both_themes.join("\n")
  end
end
