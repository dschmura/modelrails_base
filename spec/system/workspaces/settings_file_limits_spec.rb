require "rails_helper"

RSpec.describe "Workspace file limits", type: :system do
  def sign_in_new_owner_of(workspace)
    user = create(:user)
    create(:membership, :owner, user: user, workspace: workspace)
    sign_in_via_form(user)
  end

  it "lets an admin lower the PDF size and turn SVG off, and shows both saved" do
    workspace = create(:workspace, name: "Acme")
    sign_in_new_owner_of(workspace)
    visit edit_workspace_settings_path(workspace)

    fill_in "Largest PDF (MB)", with: "12"
    uncheck "Accept SVG images"
    click_button "Save file limits"

    expect(page).to have_text(I18n.t("workspaces.settings.update.success"))
    expect(page).to have_field("Largest PDF (MB)", with: "12")
    expect(page).to have_unchecked_field("Accept SVG images")
    expect(workspace.reload.file_limits).to eq({ "pdf" => { "size" => 12.megabytes }, "svg" => { "enabled" => false } })
  end

  it "names the refusal beside the section and keeps what was typed" do
    workspace = create(:workspace, name: "Acme")
    sign_in_new_owner_of(workspace)
    visit edit_workspace_settings_path(workspace)

    fill_in "Largest PDF (MB)", with: "51"
    click_button "Save file limits"

    expect(page).to have_link("PDFs can be at most 50 MB.", href: "#file_limits_pdf_size_mb")
    expect(page).to have_css("input#file_limits_pdf_size_mb[aria-invalid='true']")
    expect(find("input#file_limits_pdf_size_mb")["aria-describedby"]).to start_with("file_limits_pdf_size_mb-error")
    expect(page).to have_field("Largest PDF (MB)", with: "51")
    expect(page.evaluate_script("document.activeElement.dataset.slot")).to eq("error-summary")
  end

  it "passes axe on the settings page with the form filled and refused, in both themes" do
    workspace = create(:workspace, name: "Acme", file_limits: { "pdf" => { "size" => 5.megabytes }, "svg" => { "enabled" => false } })
    sign_in_new_owner_of(workspace)
    visit edit_workspace_settings_path(workspace)
    expect(page).to have_text("File limits")
    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "AAA violations on file limits: #{axe_violations_in_both_themes(axe_options).join("\n")}"

    fill_in "Largest PDF (MB)", with: "51"
    click_button "Save file limits"
    expect(page).to have_text("PDFs can be at most 50 MB.")
    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "AAA violations on refused file limits: #{axe_violations_in_both_themes(axe_options).join("\n")}"
  end
end
