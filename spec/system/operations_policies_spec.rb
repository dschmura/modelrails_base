require "rails_helper"

RSpec.describe "Editing a policy in the operations area", type: :system do
  def sign_in_policy_operator
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(true)
    allow(Operator).to receive(:contact).and_return("help@example.com")
    operator = create(:user, :operator, first_name: "Ana", last_name: "Ruiz", code_of_conduct_accepted_at: Time.current)
    operator.tap { sign_in_via_cookie(operator) }
  end

  def editor_path = new_operations_policy_version_path("code-of-conduct")

  def form_words(key) = I18n.t("operations.policies.form.#{key}")

  def choose_own_words(section = "about")
    within("#policy_edit_#{section}_section") { choose form_words("choices.own") }
  end

  def typing_area(section = "about") = find("#policy_edit_#{section}_own_text-content")

  def type_words(text, section = "about")
    typing_area(section).click
    page.driver.browser.keyboard.type(text)
  end

  def publish_it = click_button(form_words("publish"))

  def focused_id = page.evaluate_script("document.activeElement.id")

  def press(*keys) = page.driver.browser.keyboard.type(*keys)

  def tab_until(what)
    150.times do
      return if yield
      press(:Tab)
    end
    raise "Tab never reached #{what}"
  end

  it "can be done with the keyboard alone, and shows a mistake where the focus is" do
    sign_in_policy_operator
    visit editor_path

    tab_until("the wording") { focused_id == "policy_edit_sections_attributes_about_choice_standard" }
    press(:Down)
    tab_until("the editor") { focused_id == "policy_edit_about_own_text-content" }
    press("Typed by keyboard. ")
    tab_until("Publish") { page.evaluate_script("document.activeElement.value") == form_words("publish") }
    press(:Enter)

    expect(page).to have_css("[data-slot='error-summary']:focus", text: I18n.t("policy_documents.policy_edit.no_agreement"))
    tab_until("the mistake") { page.evaluate_script("document.activeElement.hash") == "#policy_edit_agreement" }
    press(:Enter)
    expect(page).to have_css("#policy_edit_agreement:focus")
    expect(typing_area).to have_text("Typed by keyboard.")
  end

  it "moves to the text a mistake is about" do
    sign_in_policy_operator
    visit editor_path
    choose_own_words
    type_words("{city} ")
    publish_it

    click_link I18n.t("policy_documents.policy_edit.unknown_word",
      heading: PolicyDocument.find("code_of_conduct").sections.first.heading, marker: "{city}")

    expect(page).to have_css("#policy_edit_about_own_text-content:focus")
    label_top = page.evaluate_script("document.querySelector('label[for=policy_edit_about_own_text]').getBoundingClientRect().top")
    header_bottom = page.evaluate_script("document.querySelector('header').getBoundingClientRect().bottom")
    expect(label_top).to be >= header_bottom
    # The accessibility check after each example counts buttons half under the header as too small.
    page.execute_script("window.scrollTo(0, 0)")
  end
end
