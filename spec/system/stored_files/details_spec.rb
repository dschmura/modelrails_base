require "rails_helper"

RSpec.describe "A stored file's details page", type: :system do
  include StoredFileFixtures

  def owner_on_the_details_page(details: { "taken_at" => "2026-05-04T10:20:30+02:00", "gps_latitude" => 51.5, "keywords" => %w[shore dusk] })
    stored_file = ready_stored_file
    stored_file.update!(details:)
    sign_in_via_form(stored_file.uploader)
    visit stored_file_details_path(stored_file.signed_id(purpose: :stored_file))
    stored_file
  end

  def field_name(field) = I18n.t("stored_files.details.fields.#{field}")

  def detail_row(field) = find("tr", text: field_name(field))

  def change_button(action, field) = "#{I18n.t("stored_files.details.show.#{action}")} #{field_name(field)}"

  def focused_control = page.evaluate_script("document.activeElement.textContent || document.activeElement.value").squish

  def scrolled_to = page.evaluate_script("window.scrollY")

  it "shows the owner every detail the file records, each hidden, and shows and hides the date taken in place, keeping the owner's place, passing AAA in both themes" do
    with_viewport(1024, 480) do
      stored_file = owner_on_the_details_page

      hidden = I18n.t("stored_files.details.show.hidden")
      expect(detail_row("taken_at")).to have_text(hidden).and have_text(I18n.l(Date.new(2026, 5, 4), format: :long))
      expect(detail_row("gps_latitude")).to have_text(hidden).and have_text("51.5")
      expect(detail_row("keywords")).to have_text(hidden).and have_text("shore, dusk")
      expect_aaa_in_both_themes
      find_button(change_button(:show, "taken_at")).execute_script("this.scrollIntoView({ block: 'center' })")
      before = scrolled_to
      expect(before).to be > 0

      click_button change_button(:show, "taken_at")

      expect(page).to have_no_button(change_button(:show, "taken_at"))
      expect(page).to have_text(I18n.t("stored_files.details.update.shown"))
      expect(detail_row("taken_at")).to have_text(I18n.t("stored_files.details.show.shown"))
      expect(detail_row("gps_latitude")).to have_text(hidden)
      expect(focused_control).to eq(change_button(:hide, "taken_at"))
      expect(scrolled_to).to be_within(2).of(before)
      expect(stored_file.reload.shown_details).to eq([ "taken_at" ])
      expect_aaa_in_both_themes

      click_button change_button(:hide, "taken_at")

      expect(page).to have_no_button(change_button(:hide, "taken_at"))
      expect(page).to have_text(I18n.t("stored_files.details.update.hidden"))
      expect(detail_row("taken_at")).to have_text(hidden)
      expect(focused_control).to eq(change_button(:show, "taken_at"))
      expect(stored_file.reload.shown_details).to be_empty
    end
  end

  it "says the file records no details when it has none" do
    owner_on_the_details_page(details: {})

    expect(page).to have_text(I18n.t("stored_files.details.show.none"))
    expect(page).to have_no_table
  end

  it "saves a description the owner writes, keeping focus on the save button" do
    stored_file = owner_on_the_details_page
    description = I18n.t("stored_files.details.show.description.label")
    save = I18n.t("stored_files.details.show.description.save")

    fill_in description, with: "A red lighthouse on a grey shore"
    click_button save

    expect(page).to have_text(I18n.t("stored_files.details.update.described"))
    expect(page).to have_field(description, with: "A red lighthouse on a grey shore")
    expect(focused_control).to eq(save)
    expect(stored_file.reload.description).to eq("A red lighthouse on a grey shore")
  end

  it "lets the details table scroll sideways on a 320 pixel screen, so no button is cut off, passing AAA in both themes" do
    with_viewport(320) do
      owner_on_the_details_page(details: { "taken_at" => "2026-05-04T10:20:30+02:00", "filename" => "a-very-long-file-name-without-any-breaks-at-all.jpg" })

      expect(page.evaluate_script("document.documentElement.scrollWidth")).to be <= 320
      button = find_button(change_button(:show, "filename"))
      button.execute_script("this.scrollIntoView({ inline: 'end', block: 'center' })")
      visible = button.evaluate_script(<<~JS)
        (() => {
          const own = this.getBoundingClientRect()
          const region = this.closest("table").parentElement.getBoundingClientRect()
          return own.left >= region.left - 1 && own.right <= region.right + 1 && own.right <= window.innerWidth
        })()
      JS
      expect(visible).to be(true)
      expect_aaa_in_both_themes
    end
  end
end
