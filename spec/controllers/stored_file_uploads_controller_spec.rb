require "rails_helper"

RSpec.describe StoredFileUploadsController, type: :controller do
  def upload
    post :create, params: { blob: { filename: "photo.png", byte_size: 1.kilobyte, checksum: "abc123==",
                                     content_type: "image/png" } }
  end

  describe "a route that never authorizes" do
    controller(described_class) do
      allow_unauthenticated_access

      def upload_workspace = Workspace.first
    end

    it "refuses the upload before it makes a blob" do
      blobs = ActiveStorage::Blob.count

      expect { upload }.to raise_error(Pundit::AuthorizationNotPerformedError)

      expect(ActiveStorage::Blob.count).to eq(blobs)
    end
  end

  describe "a route that names no workspace" do
    controller(described_class) do
      allow_unauthenticated_access

      def create
        skip_authorization
        super
      end
    end

    it "fails loudly, naming the missing method" do
      expect { upload }.to raise_error(NotImplementedError, /upload_workspace/)
    end
  end
end
