require "rails_helper"

RSpec.describe "Identity picker with no original to offer", type: :system do
  include ActiveJob::TestHelper

  def photo = Rails.root.join("spec/fixtures/files/stored_files/gps.jpg")

  def starts_from_current = I18n.t("identity_picker.starts_from_current")

  # A picture from before stored files, with its original not moved yet.
  def open_older_avatar
    create_user_with_avatar.tap do |user|
      sign_in_via_cookie(user)
      visit edit_settings_profile_path
      open_identity_picker
    end
  end

  def save_crop_and_purge_the_earlier_one
    perform_enqueued_jobs(only: ActiveStorage::PurgeJob) { save_crop_and_return_to_hub }
  end

  it "crops the picture as it is now, saves it, and crops the saved one next" do
    user = open_older_avatar
    earlier = user.avatar.blob
    enter_crop_view
    expect(crop_view_image_src).to include(earlier.signed_id)
    expect_cropper_image_loaded

    save_crop_and_purge_the_earlier_one
    expect(user.reload.avatar.blob).not_to eq(earlier)
    enter_crop_view

    expect(crop_view_image_src).not_to include(earlier.signed_id)
    expect_cropper_image_loaded
  end

  it "keeps the browser's own PNG as it was drawn, without cleaning it again" do
    allow(StoredFile::Cleaning).to receive(:clean_image).and_call_original
    user = create(:user)
    sign_in_via_cookie(user)
    visit edit_settings_profile_path
    open_identity_picker

    upload_photo(photo)
    save_crop_and_return_to_hub

    expect(user.reload.avatar.content_type).to eq("image/png")
    expect(StoredFile::Cleaning).not_to have_received(:clean_image)
  end

  it "says the crop starts from the logo as it is, and stops saying so for a new photo" do
    workspace = create(:workspace, :with_logo)
    sign_in_new_owner_of(workspace)
    visit edit_workspace_path(workspace)
    open_identity_picker

    enter_crop_view
    expect(page).to have_css("dialog[open] [role='note']:not([aria-live])", text: starts_from_current)
    expect_aaa_in_both_themes(axe_options)
    choose_in_crop_view(photo)

    expect(page).to have_no_css("dialog[open] [role='note']", text: starts_from_current)
    expect(page).to have_css("dialog[open] [role='note']", text: starts_from_current, visible: :hidden)
  end

  it "says nothing of the kind when the whole photo is there to crop" do
    user = create(:user)
    upload = Rack::Test::UploadedFile.new(photo, "image/jpeg")
    user.identity.apply(image: upload, image_original: upload)
    perform_enqueued_jobs(only: StoredFile::ProcessJob)
    sign_in_via_cookie(user)
    visit edit_settings_profile_path
    open_identity_picker

    enter_crop_view

    expect(page).to have_css("dialog[open] [role='note']", text: starts_from_current, visible: :hidden)
  end
end
