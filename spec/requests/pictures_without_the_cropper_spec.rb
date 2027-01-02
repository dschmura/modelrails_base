require "rails_helper"

# A hand-made request, or a fork's own form, can send a picture the cropper never drew.
RSpec.describe "A picture sent without the cropper", type: :request do
  include StoredFileFixtures

  def gps_photo = fixture_file_upload("stored_files/gps.jpg", "image/jpeg")

  def private_tags_in(bytes)
    JSON.parse(Open3.capture2("exiftool", "-j", "-n", "-", stdin_data: bytes, binmode: true).first).first.keys
        .grep(/GPS|Make|Model|Artist|Author|Copyright|Serial/)
  end

  def owner_of(workspace) = create(:user).tap { |user| create(:membership, :owner, user:, workspace:) }

  # What someone else signed in gets from the raw address and from the size the pages draw.
  def served_to_someone_else(picture)
    sign_in(create(:user))
    [ rails_storage_proxy_path(picture), rails_storage_proxy_path(picture.variant(resize_to_fill: [ 128, 128 ])) ].map do |address|
      get address
      expect(response).to have_http_status(:ok)
      response.body
    end
  end

  it "gives someone else no location or camera details from an avatar" do
    user = create(:user)
    sign_in(user)
    expect(private_tags_in(fixture_bytes("gps.jpg"))).to include("GPSLatitude", "Make")

    patch settings_avatar_path, params: { avatar: gps_photo }

    expect(served_to_someone_else(user.reload.avatar).map { private_tags_in(it) }).to eq([ [], [] ])
  end

  it "refuses an avatar that can't be cleaned, says why, and keeps the earlier one" do
    user = create(:user, :with_avatar)
    earlier = user.avatar.blob
    sign_in(user)
    truncated = fixture_file_upload("hotcell/truncated.png", "image/png")

    patch settings_avatar_path, params: { avatar: truncated }, headers: { "Accept" => "application/json" }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["error"]).to eq(ActiveModel::Error.new(user, :avatar, :not_cleaned).full_message)
    expect(user.reload.avatar.blob).to eq(earlier)
  end

  it "refuses an avatar that is no file" do
    user = create(:user)
    sign_in(user)

    statuses = [ "not a file", { "io" => "x" } ].map do |sent|
      patch settings_avatar_path, params: { avatar: sent }, headers: { "Accept" => "application/json" }
      response.status
    end

    expect(statuses).to eq([ 422, 422 ])
    expect(user.reload.avatar).not_to be_attached
  end

  it "gives someone else no location or camera details from a logo, whichever field it came in" do
    workspace = create(:workspace)
    owner = owner_of(workspace)

    served = %i[logo avatar].map do |field|
      sign_in(owner)
      patch workspace_path(workspace), params: { field => gps_photo }
      served_to_someone_else(workspace.reload.logo).map { private_tags_in(it) }
    end

    expect(served).to all(eq([ [], [] ]))
  end

  it "refuses a logo that can't be cleaned, says why, and keeps the earlier one" do
    workspace = create(:workspace, :with_logo)
    earlier = workspace.logo.blob
    sign_in(owner_of(workspace))

    patch workspace_path(workspace), params: { logo: fixture_file_upload("hotcell/truncated.png", "image/png") }, headers: { "Accept" => "application/json" }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["error"]).to eq(ActiveModel::Error.new(workspace, :logo, :not_cleaned).full_message)
    expect(workspace.reload.logo.blob).to eq(earlier)
  end
end
