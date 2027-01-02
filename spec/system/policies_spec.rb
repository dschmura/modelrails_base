require "rails_helper"

RSpec.describe "Reading the app's policies", type: :system do
  def expect_to_read_well
    expect(page.evaluate_script("document.documentElement.scrollWidth <= document.documentElement.clientWidth")).to be(true)
    expect_aaa_in_both_themes
  end

  { "a wide screen" => 1400, "a phone" => ResponsiveViewport::PHONE, "the narrowest phone" => 320 }.each do |screen, width|
    it "leads from the footer to every policy and into privacy, on #{screen}" do
      allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(true)
      privacy = PolicyDocument.find("privacy")
      create(:policy_version, policy: "privacy", number: 1, sections: privacy.standard_version.sections)

      with_viewport(width) do
        visit new_session_path
        click_button I18n.t("cookie_consent.reject_non_essential")
        within("footer") { click_link I18n.t("footer.policies") }

        expect(page).to have_css("h1", exact_text: I18n.t("policy_documents.list.title"))
        expect_to_read_well

        within("main") { click_link privacy.title, exact: true }

        expect(page).to have_css("h1", exact_text: privacy.title)
        expect(page).to have_current_path("/privacy")
        expect_to_read_well
      end
    end
  end
end
