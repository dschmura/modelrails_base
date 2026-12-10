require "rails_helper"

# The identity picker end to end over sealed originals. See /docs/developer/avatars-and-logos.
RSpec.describe "Identity picker over sealed originals", type: :system do
  include ActiveJob::TestHelper

  def gps_photo = Rails.root.join("spec/fixtures/files/stored_files/gps.jpg")

  def gps_upload = Rack::Test::UploadedFile.new(gps_photo, "image/jpeg")

  # The browser's own request for a path, with the signed-in session: its status and its bytes.
  def browser_fetch(path)
    result = cdp_evaluate_async(<<~JS)
      fetch(#{path.to_json}, { credentials: "same-origin" }).then(async (response) => {
        const bytes = new Uint8Array(await response.arrayBuffer())
        let binary = ""
        bytes.forEach((byte) => { binary += String.fromCharCode(byte) })
        arguments[arguments.length - 1]({ status: response.status, body: btoa(binary), type: response.headers.get("content-type") })
      })
    JS
    result.merge("body" => Base64.decode64(result["body"]))
  end

  def cropper_image_loaded? = page.evaluate_script("document.querySelector('.cropper-container img').naturalWidth").positive?

  describe "a user's avatar" do
    it "shows initials in the header until the crop is saved, then the browser-drawn crop while the original still processes" do
      user = create(:user)
      sign_in_via_form(user)
      visit edit_settings_profile_path
      expect(page).to have_no_css("#user_avatar_header img")

      open_identity_picker
      upload_photo(gps_photo)
      simulate_crop_adjustment
      save_crop_and_return_to_hub

      expect(page).to have_css("#user_avatar_header img[src*='/rails/active_storage/']", wait: 10)
      user.reload
      expect(StoredFile.where(holder: user).pluck(:state)).to eq([ "processing" ])
      expect(user.avatar.blob.content_type).to eq("image/png")
      expect(StoredFile::Cleaning.metadata_free?(user.avatar.download, "image/png")).to be(true)
    end

    it "re-crops from the cleaned copy through the files route once the original is ready, and its bytes carry no GPS" do
      user = create(:user)
      user.identity.apply(image: gps_upload, image_original: gps_upload)
      perform_enqueued_jobs(only: StoredFile::ProcessJob)
      sign_in_via_form(user)
      visit edit_settings_profile_path

      open_identity_picker
      enter_crop_view

      src = crop_view_image_src
      expect(src).to start_with("/files/")
      expect(src).not_to include("/rails/active_storage/")
      expect(cropper_image_loaded?).to be(true)
      served = browser_fetch(src)
      expect(served["status"]).to eq(200)
      expect(StoredFile::Cleaning.metadata_free?(served["body"], served["type"])).to be(true)
    end

    it "re-crops from the current cropped picture while the original still processes" do
      user = create(:user)
      user.identity.apply(image: gps_upload, image_original: gps_upload)
      sign_in_via_form(user)
      visit edit_settings_profile_path

      open_identity_picker
      enter_crop_view

      expect(crop_view_image_src).to include(user.reload.avatar.blob.signed_id)
      expect(cropper_image_loaded?).to be(true)
    end

    it "passes axe-core at WCAG 2.2 AAA in both themes with the cropper open on the cleaned copy" do
      user = create(:user)
      user.identity.apply(image: gps_upload, image_original: gps_upload)
      perform_enqueued_jobs(only: StoredFile::ProcessJob)
      sign_in_via_form(user)
      visit edit_settings_profile_path

      open_identity_picker
      enter_crop_view

      expect_aaa_in_both_themes(axe_options)
    end
  end

  describe "a workspace's logo" do
    it "lets a second admin re-crop from the cleaned copy without receiving the original" do
      owner = create(:user)
      admin = create(:user)
      workspace = create(:workspace)
      create(:membership, :owner, user: owner, workspace: workspace)
      create(:membership, :admin, user: admin, workspace: workspace)
      WorkspaceIdentity.new(workspace, by: owner).apply(image: gps_upload, image_original: gps_upload)
      perform_enqueued_jobs(only: StoredFile::ProcessJob)
      sign_in_via_form(admin)
      visit edit_workspace_path(workspace)

      open_identity_picker
      enter_crop_view

      src = crop_view_image_src
      expect(src).to start_with("/files/")
      expect(cropper_image_loaded?).to be(true)
      expect(browser_fetch(src)["status"]).to eq(200)
      expect(browser_fetch("#{src}/original")["status"]).to eq(404)
    end
  end
end
