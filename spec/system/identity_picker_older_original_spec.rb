require "rails_helper"

RSpec.describe "Identity picker with no original to offer", type: :system do
  include ActiveJob::TestHelper

  def photo = Rails.root.join("spec/fixtures/files/stored_files/gps.jpg")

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
end
