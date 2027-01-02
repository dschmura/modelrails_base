require "rails_helper"

RSpec.describe "A draft nobody comes back to", type: :system do
  # Every page opened from now on believes it is this much later.
  def turn_clock_forward_by(duration)
    page.driver.browser.evaluate_on_new_document(<<~JS) unless @clock_can_move
      const realNow = Date.now.bind(Date)
      Date.now = () => realNow() + Number(localStorage.getItem("spec-clock") || 0)
    JS
    @clock_can_move = true
    page.execute_script("localStorage.setItem('spec-clock', arguments[0])", duration.in_milliseconds)
  end

  def write_draft(title)
    sign_in_via_cookie(create(:user))
    visit "/draft_harness"
    fill_in "Title", with: title
    wait_for_draft("harness-main")
    wait_out_draft_autosave_window
  end

  def keys_starting(prefix) = page.evaluate_script("Object.keys(localStorage).filter((key) => key.startsWith(arguments[0]))", prefix)

  def drafts = keys_starting("draft:")

  def ends = keys_starting("draft-ends:")

  # Someone signed in is sent on to their own first page. The sweep has run once it has loaded.
  def open_the_app
    visit new_session_path
    expect(page).to have_css("html[data-controller]")
    page.evaluate_async_script("const done = arguments[0]; document.readyState === 'complete' ? setTimeout(done, 200) : addEventListener('load', () => setTimeout(done, 200))")
  end

  it "stays while it is still offered, and goes when any page is opened after two days" do
    write_draft("Half a story")

    turn_clock_forward_by(47.hours)
    open_the_app
    expect(drafts).to include(/\Adraft:v1:.*harness-main\z/)

    turn_clock_forward_by(49.hours)
    open_the_app
    expect(drafts).to be_empty

    open_the_app
    expect(ends).to be_empty
  end

  it "goes without signing in again" do
    write_draft("Half a story")
    page.driver.browser.cookies.clear

    turn_clock_forward_by(49.hours)
    open_the_app

    expect(drafts).to be_empty
  end

  it "takes nothing else from the browser with it" do
    write_draft("Half a story")
    page.execute_script("localStorage.setItem('draft-of-something-else', 'kept'); localStorage.setItem('theme', 'dark')")

    turn_clock_forward_by(49.hours)
    open_the_app

    expect(page.evaluate_script("[ 'draft-of-something-else', 'theme' ].map((key) => localStorage.getItem(key))")).to eq(%w[kept dark])
  end

  it "stays as long as its own form offers it" do
    sign_in_via_cookie(create(:user))
    visit "/draft_harness"
    page.execute_script("document.querySelector('#harness-main').dataset.formDraftExpiresInHoursValue = '72'")
    fill_in "Title", with: "Half a story"
    wait_for_draft("harness-main")

    turn_clock_forward_by(71.hours)
    open_the_app

    expect(drafts).to include(/harness-main\z/)
  end

  it "goes on time though someone typed beside the offer without taking it" do
    write_draft("Half a story")
    turn_clock_forward_by(40.hours)
    visit "/draft_harness"
    expect(page).to have_button(I18n.t("form_draft.discard"))
    fill_in "Title", with: "Something else"
    wait_out_draft_autosave_window

    turn_clock_forward_by(49.hours)
    open_the_app

    expect(drafts).to be_empty
  end

  it "counts from the words typed since, once the older draft is discarded" do
    write_draft("Half a story")
    turn_clock_forward_by(40.hours)
    visit "/draft_harness"
    expect(page).to have_button(I18n.t("form_draft.discard"))
    fill_in "Title", with: "Something else"
    2.times { wait_out_draft_autosave_window }
    click_button I18n.t("form_draft.discard")
    wait_out_draft_autosave_window

    turn_clock_forward_by(49.hours)
    open_the_app

    expect(drafts).to include(/\Adraft:v1:.*harness-main\z/)
  end

  it "counts from the moment it was put back in the form" do
    write_draft("Half a story")
    turn_clock_forward_by(40.hours)
    visit "/draft_harness"
    click_button I18n.t("form_draft.recover")
    expect(page).to have_field("Title", with: "Half a story")
    2.times { wait_out_draft_autosave_window }

    turn_clock_forward_by(49.hours)
    open_the_app

    expect(drafts).to include(/\Adraft:v1:.*harness-main\z/)
  end

  it "counts from the words typed since, once the offer has run out and is taken" do
    write_draft("Half a story")
    turn_clock_forward_by(47.hours)
    visit "/draft_harness"
    expect(page).to have_button(I18n.t("form_draft.recover"))
    fill_in "Title", with: "Something else"
    2.times { wait_out_draft_autosave_window }

    turn_clock_forward_by(49.hours)
    click_button I18n.t("form_draft.recover")
    2.times { wait_out_draft_autosave_window }
    open_the_app
    expect(drafts).to include(/\Adraft:v1:.*harness-main\z/)

    visit "/draft_harness"
    click_button I18n.t("form_draft.recover")
    expect(page).to have_field("Title", with: "Something else")
  end

  it "has an end of its own when the page is left before the draft is written" do
    sign_in_via_cookie(create(:user))
    visit "/draft_harness"
    fill_in "Title", with: "Half a story"
    page.execute_script("Turbo.visit(arguments[0])", new_session_path)
    wait_for_draft("harness-main")

    expect(ends).to include(/harness-main\z/)
  end

  it "goes without stopping a form that is still open in another tab" do
    write_draft("Half a story")
    turn_clock_forward_by(47.hours)
    visit "/draft_harness"
    click_button I18n.t("form_draft.recover")
    2.times { wait_out_draft_autosave_window }
    turn_clock_forward_by(100.hours)
    writing = current_window

    within_window(open_new_window) do
      open_the_app
      page.execute_script("const later = Date.now() + arguments[0]; Date.now = () => later; document.dispatchEvent(new Event('turbo:load'))", 100.hours.in_milliseconds)
      expect(drafts).to be_empty
    end
    within_window(writing) { fill_in "Title", with: "A whole story" }
    wait_for_draft("harness-main")

    expect(drafts).to include(/\Adraft:v1:.*harness-main\z/)
  end

  it "stays for a week when it was written before the app kept its end" do
    write_draft("Half a story")
    page.execute_script("Object.keys(localStorage).filter((key) => key.startsWith('draft-ends:')).forEach((key) => localStorage.removeItem(key))")

    turn_clock_forward_by(1.hour)
    open_the_app
    turn_clock_forward_by(7.days)
    open_the_app
    expect(drafts).to include(/\Adraft:v1:.*harness-main\z/)

    turn_clock_forward_by(7.days + 2.hours)
    open_the_app
    expect(drafts).to be_empty
  end
end
