require "rails_helper"

RSpec.describe "Agreeing to several policies at once", type: :system do
  def someone_who_owes_both(signed_in: true)
    conduct_required
    add_content_policy
    create(:policy_version, policy: "code_of_conduct", published_at: 1.hour.ago)
    create(:policy_version, policy: "content", published_at: 1.hour.ago)
    create(:user).tap { |member| sign_in_via_cookie(member) if signed_in }
  end

  def agree = click_button(I18n.t("policy_agreements.show.agree"))

  { "a wide screen" => 1400, "the narrowest phone" => 320 }.each do |screen, width|
    it "stops a member once for everything they owe, on #{screen}" do
      member = someone_who_owes_both

      with_viewport(width) do
        visit edit_settings_profile_path

        expect(page).to have_css("h1", exact_text: I18n.t("policy_agreements.show.title"))
        expect(page).to have_css("h2", exact_text: PolicyDocument.find("code_of_conduct").title)
        expect(page).to have_css("h2", exact_text: PolicyDocument.find("content").title)
        expect_a_readable_page

        agree

        expect(page).to have_text(I18n.t("policy_agreements.create.agreed"))
        expect(member.reload.policies_owed).to be_empty
        visit edit_settings_profile_path
        expect(page).to have_current_path(edit_settings_profile_path)
      end
    end

    it "moves focus to a message about what someone did just before, which doesn't come back, on #{screen}" do
      member = someone_who_owes_both(signed_in: false)

      with_viewport(width) do
        visit policy_agreement_path
        sign_in_via_form(member)

        expect(page).to have_css("[role=group]:focus", exact_text: I18n.t("magic_link_callbacks.show.signed_in"))
        expect_a_readable_page

        # A click would leave the pointer on a link of the next page, which is then loaded ahead.
        first(:link, I18n.t("policy_documents.version.all")).send_keys(:enter)
        expect(page).to have_no_css("h1", exact_text: I18n.t("policy_agreements.show.title"))
        page.go_back

        expect(page).to have_css("h1", exact_text: I18n.t("policy_agreements.show.title"))
        expect(page).to have_no_text(I18n.t("magic_link_callbacks.show.signed_in"))
      end
    end

    it "moves focus to the message when words changed while they read, on #{screen}" do
      someone_who_owes_both

      with_viewport(width) do
        visit policy_agreement_path
        expect(page).to have_button(I18n.t("policy_agreements.show.agree"))
        create(:policy_version, policy: "content", number: 2, note: "Added photos")
        agree

        expect(page).to have_css("[role=group]:focus", text: I18n.t("policy_documents.agreement.changed"))
        expect(page).to have_css("[role=group]:focus", text: "#{PolicyDocument.find("content").title}: Added photos")
        expect_a_readable_page

        agree

        expect(page).to have_text(I18n.t("policy_agreements.create.agreed"))
      end
    end
  end
end
