require "rails_helper"

RSpec.describe "The cookies page", type: :system do
  def table_box = "[role=region]:has(> table)"

  def expect_to_read_well
    expect(page).to have_table(I18n.t("policy_documents.version.cookies.caption"))
    page.document.synchronize do
      extra = page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth")
      raise Capybara::ExpectationNotMet, "the page scrolls sideways by #{extra}px" if extra.positive?
    end
    expect_aaa_in_both_themes
  end

  def how_far(measure) = page.evaluate_script("document.querySelector('#{table_box}').#{measure}")

  { "a wide screen" => 1400, "the narrowest phone" => 320 }.each do |screen, width|
    it "is where the banner leads, and reads well on #{screen}" do
      show_template_sections
      list_optional_cookie

      with_viewport(width) do
        visit new_session_path
        click_link I18n.t("biscuit.banner.learn_more")

        expect(page).to have_css("h1", exact_text: cookie_words("title"))
        expect(page).to have_current_path("/cookies")
        expect(page).to have_text(cookie_words("list.optional"))
        dismiss_cookie_banner
        expect_to_read_well
      end
    end
  end

  it "scrolls its table, not itself, with the keyboard on a phone" do
    show_template_sections
    list_only_necessary_cookies

    with_viewport(320) do
      visit cookie_policy_path
      expect_to_read_well
      expect(how_far("scrollWidth")).to be > how_far("clientWidth")

      tab_until_focused(table_box)
      expect(outline_is_cut_off?).to be(false)
      cdp_press("ArrowRight")

      page.document.synchronize { raise Capybara::ExpectationNotMet, "the table didn't move" unless how_far("scrollLeft").positive? }
    end
  end

  it "shows everyone the words an operator publishes around the table, and keeps the earlier ones" do
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(false)
    show_template_sections
    list_only_necessary_cookies
    create(:policy_version, policy: "cookies", number: 1, sections: PolicyDocument.find("cookies").standard_version.sections)
    sign_in_via_cookie(create(:user, :operator))

    visit new_operations_policy_version_path("cookies")
    within("#policy_edit_list_section") { choose I18n.t("operations.policies.form.choices.own") }
    find("#policy_edit_list_own_text-content").click
    page.driver.browser.keyboard.type("We counted them twice. ")
    fill_in I18n.t("operations.policies.form.note"), with: "Says we counted"
    click_button I18n.t("operations.policies.form.publish")
    expect(page).to have_text(I18n.t("operations.policies.versions.create.success", number: 2))

    visit cookie_policy_path
    expect(page).to have_text("We counted them twice.")
    expect_to_read_well

    click_link I18n.t("policy_documents.version.all")
    expect(page).to have_text("Says we counted")
    click_link I18n.t("policy_documents.history.number", number: 1)
    expect(page).to have_table(I18n.t("policy_documents.version.cookies.earlier_caption"))
    expect(page).to have_text(cookie_words("list.only_needed"))
    expect(page).to have_no_text("We counted them twice.")
  end
end
