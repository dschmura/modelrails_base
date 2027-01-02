require "rails_helper"

RSpec.describe "Editing a policy in the operations area", type: :system do
  include PrivacyPolicyDocument

  def sign_in_policy_operator
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(true)
    allow(Operator).to receive(:contact).and_return("help@example.com")
    operator = create(:user, :operator, first_name: "Ana", last_name: "Ruiz", code_of_conduct_accepted_at: Time.current)
    operator.tap { sign_in_via_cookie(operator) }
  end

  # Nobody is asked to agree again.
  def publish_quietly(number, **attributes) = create(:policy_version, number: number, agreement_since: 1.day.ago, **attributes)

  def editor_path(policy = "code-of-conduct") = new_operations_policy_version_path(policy)

  def form_words(key) = I18n.t("operations.policies.form.#{key}")

  # The id of something in the first section, such as its editor.
  def first_id(part) = "policy_edit_#{first_section.key}_#{part}"

  def choose_own_words
    within("##{first_id("section")}") { choose form_words("choices.own") }
  end

  def typing_area = find("##{first_id("own_text-content")}")

  def type_words(text)
    typing_area.click
    page.driver.browser.keyboard.type(text)
  end

  def publish_it = click_button(form_words("publish"))

  def have_mistake(text) = have_css("[data-slot='error-summary'] li", text: text)

  def focused_id = page.evaluate_script("document.activeElement.id")

  def press(*keys) = page.driver.browser.keyboard.type(*keys)

  def tab_until(what)
    150.times do
      return if yield
      press(:Tab)
    end
    raise "Tab never reached #{what}"
  end

  # The editor's toolbar takes a moment to fold its buttons away after the page gets narrower.
  def expect_no_sideways_scrolling
    page.document.synchronize do
      extra = page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth")
      raise Capybara::ExpectationNotMet, "#{page.current_path} scrolls sideways by #{extra}px" if extra.positive?
    end
  end

  def expect_good_on_desktop_and_phone(path = nil, phone: ResponsiveViewport::PHONE)
    visit path if path
    yield if block_given?
    expect_aaa_in_both_themes
    with_viewport(phone) do
      expect_no_sideways_scrolling
      expect_aaa_in_both_themes
    end
  end

  it "goes from the navigation to new words that a member is stopped for once" do
    sign_in_policy_operator
    member = create(:user, code_of_conduct_accepted_at: 1.hour.ago)

    visit operations_root_path
    click_link I18n.t("operations.nav.policies")
    click_link "#{I18n.t("operations.policies.policy.edit")} #{PolicyDocument.find("code_of_conduct").title}"
    choose_own_words
    type_words("Bring cake. ")
    choose form_words("agreement.everyone")
    publish_it
    expect(page).to have_button(I18n.t("policy_agreements.show.agree"))

    sign_in_via_cookie(member)
    visit workspaces_path
    expect(page).to have_css("p", text: "Bring cake.")
    click_button I18n.t("policy_agreements.show.agree")
    expect(page).to have_text(I18n.t("policy_agreements.create.agreed"))

    visit workspaces_path
    expect(page).to have_current_path(workspaces_path)
  end

  it "can be done with the keyboard alone, and shows a mistake where the focus is" do
    sign_in_policy_operator
    visit editor_path

    tab_until("the wording") { focused_id == "policy_edit_sections_attributes_#{first_section.key}_choice_standard" }
    press(:Down)
    tab_until("the editor") { focused_id == first_id("own_text-content") }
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
      heading: first_section.heading, marker: "{city}")

    expect(page).to have_css("##{first_id("own_text")}-content:focus")
    label_top = page.evaluate_script("document.querySelector('label[for=#{first_id("own_text")}]').getBoundingClientRect().top")
    header_bottom = page.evaluate_script("document.querySelector('header').getBoundingClientRect().bottom")
    expect(label_top).to be >= header_bottom
    # The accessibility check after each example counts buttons half under the header as too small.
    page.execute_script("window.scrollTo(0, 0)")
  end

  it "shows an editor only for our own words, with nothing a policy can't keep" do
    sign_in_policy_operator
    visit editor_path
    expect(page).to have_css("[data-standard-wording]", count: described_sections.size)
    expect(page).to have_no_css("lexxy-editor")

    choose_own_words

    expect(page).to have_css("lexxy-editor", count: 1)
    expect(page).to have_no_css("##{first_id("section")} [data-standard-wording]")
    offered = <<~JS
      Array.from(document.querySelectorAll("##{first_id("own_text")} lexxy-toolbar [name]"))
        .filter((button) => button.checkVisibility()).map((button) => button.name)
    JS
    expect(page.evaluate_script(offered)).to match_array(%w[bold italic format link quote unordered-list ordered-list undo redo])

    with_viewport(ResponsiveViewport::PHONE) do
      expect(page).to have_css("##{first_id("own_text")} .lexxy-editor__toolbar-overflow button[title='More options']")
      find("##{first_id("own_text")} button[title='More options']").click
      names = page.evaluate_script(offered)
      expect(names).to include("bold", "redo")
      expect(names & %w[underline strikethrough highlight divider image file table code]).to be_empty
      small = page.evaluate_script(<<~JS)
        Array.from(document.querySelectorAll("##{first_id("own_text")} lexxy-toolbar button"))
          .filter((button) => button.checkVisibility()).map((button) => button.getBoundingClientRect())
          .filter((box) => box.width < 44 || box.height < 44).length
      JS
      expect(small).to eq(0)
    end
  end

  it "offers the words back after confirming who you are, in an editor that was hidden too" do
    operator = sign_in_policy_operator
    visit editor_path
    choose_own_words
    type_words("Kept words. ")
    wait_out_draft_autosave_window
    wait_for_draft("policy_edit_code_of_conduct")
    operator.sessions.update_all(reauthenticated_at: nil)

    publish_it
    fill_in I18n.t("settings.reauthentications.new.password_label"), with: "SecureP@ssw0rd123!"
    click_button I18n.t("settings.reauthentications.new.password_submit")

    expect(page).to have_current_path(editor_path)
    expect(page).to have_no_css("lexxy-editor")
    click_button I18n.t("form_draft.recover")
    expect(typing_area).to have_text("Kept words.")
    expect(PolicyVersion.count).to eq(0)
  end

  it "says who published since, when the words come from a draft on an earlier version" do
    sign_in_policy_operator
    publish_quietly(1)
    visit editor_path
    choose_own_words
    type_words("Written on version 1. ")
    wait_out_draft_autosave_window
    wait_for_draft("policy_edit_code_of_conduct")
    visit operations_policies_path
    publish_quietly(2, publisher: create(:user, first_name: "Ben", last_name: "Okoro"))

    visit editor_path
    click_button I18n.t("form_draft.recover")
    fill_in form_words("note"), with: "New start"
    choose form_words("agreement.nobody")
    publish_it

    expect(page).to have_mistake("Ben Okoro")
    expect(typing_area).to have_text("Written on version 1.")
    expect(PolicyVersion.count).to eq(2)
  end

  it "publishes a recovered draft with the standard wording on the page, not the one it was written beside" do
    sign_in_policy_operator
    visit editor_path
    choose_own_words
    type_words("Kept words. ")
    wait_out_draft_autosave_window
    wait_for_draft("policy_edit_code_of_conduct")
    visit operations_policies_path
    reword(second_section, "Reworded meanwhile.")

    visit editor_path
    expect(page).to have_css("#policy_edit_#{second_section.key}_section", text: "Reworded meanwhile.")
    click_button I18n.t("form_draft.recover")
    status = find("[data-form-draft-target=status]", text: /\d/, visible: :all)
    expect(status.text(:all)).to eq(I18n.t("form_draft.restored_other").sub("%{count}", status.text(:all)[/\d+/]))
    choose form_words("agreement.nobody")
    publish_it

    expect(page).to have_current_path(operations_policies_path)
    expect(PolicyVersion.sole.sections.second["html"]).to include("Reworded meanwhile.")
  end

  it "offers no draft to someone who only looked" do
    operator = sign_in_policy_operator
    visit editor_path
    expect(page).to have_css("lexxy-editor .lexxy-editor__content", visible: :all, count: described_sections.size)
    wait_out_draft_autosave_window

    visit operations_policies_path

    saved = page.evaluate_script("localStorage.getItem(arguments[0])", draft_storage_key(operator, "policy_edit_code_of_conduct"))
    expect(saved).to be_nil
  end

  it "opens a preview beside the form, which keeps its words and its draft" do
    operator = sign_in_policy_operator
    visit editor_path
    choose_own_words
    type_words("Seen first. ")
    wait_out_draft_autosave_window
    wait_for_draft("policy_edit_code_of_conduct")
    saved = -> { page.evaluate_script("localStorage.getItem(arguments[0])", draft_storage_key(operator, "policy_edit_code_of_conduct")) }
    before = saved.call

    preview = window_opened_by { click_button form_words("preview") }

    within_window(preview) do
      expect(page).to have_css("[role=note]", text: I18n.t("policy_documents.version.preview"))
      expect(page).to have_css("p", text: "Seen first.")
      expect_good_on_desktop_and_phone
    end
    preview.close
    expect(typing_area).to have_text("Seen first.")
    expect(before).to be_present
    expect(saved.call).to eq(before)
  end

  it "opens a preview when Enter is pressed in a complete form, and publishes only when Publish is pressed" do
    sign_in_policy_operator
    visit editor_path
    choose_own_words
    type_words("Ready to go. ")
    wait_out_draft_autosave_window
    wait_for_draft("policy_edit_code_of_conduct")
    choose form_words("agreement.nobody")

    answer = find_field(form_words("agreement.nobody"))
    wording = find("##{first_id("section")} input[type=radio][value=own]")
    included = find("##{first_id("section")} [role=switch]")
    [ answer, wording, included ].each do |field|
      preview = window_opened_by { field.send_keys(:enter) }
      within_window(preview) { expect(page).to have_css("p", text: "Ready to go.") }
      preview.close
    end
    expect(PolicyVersion.count).to eq(0)

    visit editor_path
    click_button I18n.t("form_draft.recover")
    expect(typing_area).to have_text("Ready to go.")
    publish_it
    expect(page).to have_current_path(operations_policies_path)
    expect(PolicyVersion.count).to eq(1)
  end

  describe "how long deleted things are kept" do
    def open_privacy_editor
      add_privacy_policy
      sign_in_policy_operator
      visit editor_path("privacy")
    end

    def choose_never = select(form_words("kept.never"), from: form_words("kept.label"))

    def have_warning = have_css("[role=status] [role=note]", text: form_words("kept.warning.title"))

    def box = find_field(form_words("kept.warning.confirm"))

    it "can be changed to never with the keyboard alone: the choice, then the warning, then its box" do
      open_privacy_editor
      region = find("[role=status]:has(#policy_edit_forever_warning)", visible: :all)
      expect(region.text).to eq("")

      tab_until("the choice") { focused_id == "policy_edit_deleted_after" }
      press("Never")
      expect(page).to have_warning
      expect(region.text).to include(form_words("kept.warning.text"))
      press(:Tab)
      expect(focused_id).to eq("policy_edit_keep_forever")
      press(:Space)
      tab_until("Publish") { page.evaluate_script("document.activeElement.value") == form_words("publish") }
      press(:Enter)

      expect(page).to have_current_path(operations_policies_path)
      expect(DeletedRetention.in_force).to eq("forever")
    end

    it "asks nothing more for a number, and takes the warning away" do
      open_privacy_editor
      choose_never
      expect(page).to have_warning

      select I18n.t("operations.policies.form.kept.after", count: 90), from: form_words("kept.label")

      expect(page).to have_no_css("#policy_edit_forever_warning")
      expect(page).to have_no_field(form_words("kept.warning.confirm"))
      publish_it
      expect(page).to have_current_path(operations_policies_path)
      expect(DeletedRetention.in_force).to eq(90)
    end

    it "refuses our own words that are still about another time, keeps them, and takes them once changed" do
      open_privacy_editor
      within("#policy_edit_deleted_section") { choose form_words("choices.own") }
      area = find("#policy_edit_deleted_own_text-content")
      area.click
      press("x")
      press(:Backspace)
      choose_never
      box.click
      publish_it

      heading = I18n.t("privacy_policy.deleted.heading")
      expect(page).to have_mistake(I18n.t("policy_documents.policy_edit.another_time", heading: heading))
      area = find("#policy_edit_deleted_own_text-content")
      expect(area).to have_text("{deleted_after}")
      area.click
      press("Our lawyers ask for this. ")
      publish_it
      expect(page).to have_current_path(operations_policies_path)
      expect(PolicyVersion.sole.sections.first["html"]).to include("Our lawyers ask for this.")
    end

    it "comes back with a recovered draft, but the tick beside never doesn't" do
      open_privacy_editor
      choose_never
      box.click
      wait_out_draft_autosave_window
      wait_for_draft("policy_edit_privacy")
      visit operations_policies_path

      visit editor_path("privacy")
      expect(page).to have_no_css("#policy_edit_forever_warning")
      click_button I18n.t("form_draft.recover")

      expect(page).to have_warning
      expect(box).not_to be_checked
      publish_it
      click_link I18n.t("policy_documents.policy_edit.no_reason")
      expect(page).to have_css("#policy_edit_keep_forever:focus")
      expect(page).to have_select(form_words("kept.label"), selected: form_words("kept.never"))
      expect(PolicyVersion.count).to eq(0)
      page.execute_script("window.scrollTo(0, 0)")
    end

    it "reads well in both themes and on a phone, with the warning and its mistake too" do
      deploy_keeping("45")
      open_privacy_editor

      expect_good_on_desktop_and_phone
      expect_good_on_desktop_and_phone do
        choose_never
        expect(page).to have_warning
      end
      expect_good_on_desktop_and_phone do
        publish_it
        expect(page).to have_mistake(I18n.t("policy_documents.policy_edit.no_reason"))
      end
    end
  end

  describe "a section with several wordings" do
    def open_wordings_editor(**options)
      add_policy_with_wordings(**options)
      sign_in_policy_operator
      visit editor_path("cookies")
    end

    def in_section(key, &block) = within("#policy_edit_#{key}_section", &block)

    def pick(key, label) = in_section(key) { choose label }

    def editor_in(key) = find("#policy_edit_#{key}_own_text-content")

    def add_words(key, text)
      editor_in(key).click
      press(text)
    end

    def keep_a_draft
      wait_out_draft_autosave_window
      wait_for_draft("policy_edit_cookies")
    end

    it "has each button level with its label, with words beside it or not" do
      open_wordings_editor

      apart = page.evaluate_script(<<~JS)
        Array.from(document.querySelectorAll("#policy_edit_age_section input[type=radio]"), (radio) => {
          const [ button, label ] = [ radio, radio.labels[0] ].map((part) => part.getBoundingClientRect())
          return Math.abs(button.top + button.height / 2 - label.top - label.height / 2)
        })
      JS

      expect(apart).to match([ be < 2, be < 2, be < 2 ])
    end

    it "sends an operator who picked none to the section, and publishes the one they pick" do
      open_wordings_editor(hidden_until_published: true)
      expect_good_on_desktop_and_phone(phone: 320)

      publish_it
      mistake = I18n.t("policy_documents.policy_edit.no_choice", heading: wordings_words(:age))
      expect(page).to have_mistake(mistake)
      expect_good_on_desktop_and_phone(phone: 320)
      click_link mistake
      expect(page).to have_css("#policy_edit_age_section:focus")
      pick "age", wordings_words(:sixteen)
      publish_it
      expect(page).to have_text(I18n.t("operations.policies.versions.create.success", number: 1))

      visit app_cookies_path
      expect(page).to have_css("p", exact_text: "Be at least 16 to use #{I18n.t("application.name")}.")
      expect(page).to have_no_text("Be at least 13")
    end

    it "starts our own words from the last wording picked, with its names still in braces" do
      open_wordings_editor

      pick "use", wordings_words(:ask)
      pick "use", form_words("choices.own")
      expect(editor_in("use")).to have_text("{app_name} asks you first.", exact: true)
      pick "use", wordings_words(:app_only)
      pick "use", form_words("choices.own")
      expect(editor_in("use").all("p, li").map(&:text)).to eq([ "We store what you post.", "Nothing else." ])

      pick "age", form_words("choices.own")
      expect(editor_in("age")).to have_text("Be at least 13 to use {app_name}.", exact: true)
    end

    it "keeps what someone typed while they look at the wordings again" do
      open_wordings_editor
      pick "use", form_words("choices.own")
      add_words "use", "Typed. "

      pick "use", wordings_words(:ask)
      expect(page).to have_no_css("#policy_edit_use_own_text")
      pick "use", form_words("choices.own")

      expect(editor_in("use")).to have_text("Typed.").and have_no_text("asks you first")
    end

    it "keeps our own words that are published already" do
      add_policy_with_wordings
      stored = { "key" => "use", "heading" => "Use", "choice" => "own", "included" => true, "source" => "<p>Ours.</p>", "html" => "<p>Ours.</p>" }
      publish_quietly(1, policy: "cookies", sections: [ stored ])
      open_wordings_editor

      pick "use", wordings_words(:ask)
      pick "use", form_words("choices.own")

      expect(editor_in("use")).to have_text("Ours.", exact: true)
    end

    it "keeps the words of a recovered draft" do
      open_wordings_editor
      pick "use", form_words("choices.own")
      add_words "use", "Kept words. "
      pick "use", wordings_words(:ask)
      keep_a_draft
      visit operations_policies_path

      visit editor_path("cookies")
      click_button I18n.t("form_draft.recover")
      in_section("use") { expect(page).to have_checked_field(wordings_words(:ask)) }
      pick "use", form_words("choices.own")

      expect(editor_in("use")).to have_text("Kept words.").and have_no_text("asks you first")
    end

    it "still knows the wording picked, and still keeps typed words, after a refused publish" do
      open_wordings_editor
      pick "use", wordings_words(:ask)
      pick "age", form_words("choices.own")
      add_words "age", "{city} "
      publish_it
      expect(page).to have_mistake("{city}")

      pick "age", wordings_words(:sixteen)
      pick "age", form_words("choices.own")
      pick "use", form_words("choices.own")

      expect(editor_in("age")).to have_text("{city}").and have_no_text("16")
      expect(editor_in("use")).to have_text("{app_name} asks you first.", exact: true)
      page.execute_script("window.scrollTo(0, 0)")
    end

    it "goes on working after the page refreshes itself, with a wording picked before or after" do
      open_wordings_editor
      refresh_this_page
      pick "use", wordings_words(:ask)
      refresh_this_page

      pick "use", form_words("choices.own")

      expect(editor_in("use")).to have_text("{app_name} asks you first.", exact: true)
    end
  end

  it "publishes a table with no words of our own, which scrolls in its own box on a phone" do
    sign_in_policy_operator
    add_cookies_policy(words_after_table: false)
    publish_quietly(1, policy: "cookies", sections: PolicyDocument.find("cookies").standard_version.sections)
    table = "[role=region]:has(> table)"
    scrolls = -> { page.evaluate_script("(box => box.scrollWidth > box.clientWidth)(document.querySelector('#{table}'))") }

    expect_good_on_desktop_and_phone(editor_path("cookies")) { expect(page).to have_css(table) }
    with_viewport(ResponsiveViewport::PHONE) { expect(scrolls.call).to be(true) }
    within("#policy_edit_list_section") { choose form_words("choices.own") }
    expect(page).to have_css("#policy_edit_list_own_text-content", exact_text: "")
    fill_in form_words("note"), with: "Fewer words"
    publish_it
    expect(page).to have_text(I18n.t("operations.policies.versions.create.success", number: 2))

    expect_good_on_desktop_and_phone(policy_version_path("cookies", 2)) { expect(page).to have_css(table) }
    with_viewport(ResponsiveViewport::PHONE) { expect(scrolls.call).to be(true) }
    expect_good_on_desktop_and_phone(policy_version_path("cookies", 1)) do
      expect(page).to have_css("caption", text: I18n.t("policy_documents.version.cookies.earlier_caption"))
    end
  end

  it "reads well on every page, in both themes and on a phone" do
    sign_in_policy_operator
    publish_quietly(1)
    version = publish_quietly(2, note: "Shorter")

    expect_good_on_desktop_and_phone(operations_policies_path) { expect(page).to have_css("h1", text: I18n.t("operations.policies.index.title")) }
    expect_good_on_desktop_and_phone(operations_policy_versions_path("code-of-conduct")) { expect(page).to have_text("Shorter") }
    expect_good_on_desktop_and_phone(policy_version_path("code-of-conduct", version)) { expect(page).to have_css("h1") }
    expect_good_on_desktop_and_phone(operations_policy_version_path("code-of-conduct", version)) { expect(page).to have_css("h1") }
    expect_good_on_desktop_and_phone(editor_path) { expect(page).to have_css("[role=note]", text: form_words("differs.title")) }
    expect_good_on_desktop_and_phone do
      choose_own_words
      type_words("{city} ")
      publish_quietly(3)
      publish_it
      expect(page).to have_mistake("{city}")
      expect(page).to have_css("[data-slot='error-summary'] a[href='#{operations_policy_version_path("code-of-conduct", 3)}']")
    end
  end
end
