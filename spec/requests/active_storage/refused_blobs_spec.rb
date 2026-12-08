require "rails_helper"

RSpec.describe "Active Storage's stock routes", type: :request do
  include StoredFileFixtures

  def signed_in_with_file
    uploader = create(:user)
    sign_in(uploader)
    ready_stored_file(uploader:)
  end

  def other_blob
    ActiveStorage::Blob.create_and_upload!(io: file_fixture("avatar.png").open, filename: "avatar.png", content_type: "image/png")
  end

  describe "for a stored file's blob" do
    it "refuses the blob redirect" do
      stored_file = signed_in_with_file

      get rails_storage_redirect_path(stored_file.file.blob)

      expect(response).to have_http_status(:not_found)
    end

    it "refuses the blob proxy" do
      stored_file = signed_in_with_file

      get rails_storage_proxy_path(stored_file.file.blob)

      expect(response).to have_http_status(:not_found)
    end

    it "refuses the original's blob" do
      stored_file = signed_in_with_file

      get rails_storage_proxy_path(stored_file.original.blob)

      expect(response).to have_http_status(:not_found)
    end

    it "refuses a sized copy's own blob" do
      stored_file = signed_in_with_file

      get rails_storage_proxy_path(stored_file.sized(640).image.blob)

      expect(response).to have_http_status(:not_found)
    end

    it "refuses the representation redirect" do
      stored_file = signed_in_with_file

      get rails_storage_redirect_path(stored_file.sized(640))

      expect(response).to have_http_status(:not_found)
    end

    it "refuses the representation proxy, and makes no new variant first" do
      stored_file = signed_in_with_file
      variant = stored_file.file.variant(resize_to_limit: [ 10, 10 ])

      expect { get rails_storage_proxy_path(variant) }.not_to change(ActiveStorage::VariantRecord, :count)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "for any other blob" do
    it "leaves the blob redirect alone" do
      sign_in(create(:user))

      get rails_storage_redirect_path(other_blob)

      expect(response).to have_http_status(:found)
    end

    it "leaves the representation proxy alone" do
      sign_in(create(:user))

      get rails_storage_proxy_path(other_blob.variant(resize_to_limit: [ 8, 8 ]))

      expect(response).to have_http_status(:ok)
    end
  end
end
