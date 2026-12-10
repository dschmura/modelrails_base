require "rails_helper"

RSpec.describe StoredFile do
  include ActiveJob::TestHelper
  include StoredFileFixtures

  def blob_from_before(bytes = fixture_bytes("gps.jpg"), filename: "chart.jpg", content_type: "image/jpeg")
    ActiveStorage::Blob.create_and_upload!(io: StringIO.new(bytes), filename:, content_type:)
  end

  describe "rehoming" do
    describe ".rehome_blob!" do
      it "makes the blob's bytes a processing stored file the document holds, in its workspace, uploaded by the given user" do
        resource = create(:resource)
        blob = blob_from_before

        stored_file = StoredFile.rehome_blob!(blob, holder: resource.resourceable, uploader: resource.created_by)

        expect(stored_file.reload).to have_attributes(holder: resource.resourceable, uploader: resource.created_by, workspace: resource.project.workspace,
                                                      kind: "image", state: "processing")
        expect(stored_file.upload.download).to eq(fixture_bytes("gps.jpg"))
        expect(stored_file.upload.filename.to_s).to eq("upload")
      end

      it "enqueues processing at the new file's revision" do
        resource = create(:resource)

        stored_file = StoredFile.rehome_blob!(blob_from_before, holder: resource.resourceable, uploader: resource.created_by)

        expect(StoredFile::ProcessJob).to have_been_enqueued.with(stored_file, stored_file.revision)
      end
    end
  end
end
