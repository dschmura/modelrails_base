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

      it "returns the same stored file, processed since, and enqueues nothing more, when the same blob is re-homed again for the same document" do
        resource = create(:resource)
        blob = blob_from_before
        first = StoredFile.rehome_blob!(blob, holder: resource.resourceable, uploader: resource.created_by)
        first.process(first.revision)
        clear_enqueued_jobs

        again = StoredFile.rehome_blob!(blob, holder: resource.resourceable, uploader: resource.created_by)

        expect(again).to eq(first)
        expect(again.state).to eq("ready")
        expect(StoredFile.where(holder: resource.resourceable).count).to eq(1)
        expect(StoredFile::ProcessJob).not_to have_been_enqueued
      end

      it "makes another document its own stored file from the same blob" do
        first = create(:resource)
        second = create(:resource, project: first.project)
        blob = blob_from_before
        held_by_first = StoredFile.rehome_blob!(blob, holder: first.resourceable, uploader: first.created_by)

        held_by_second = StoredFile.rehome_blob!(blob, holder: second.resourceable, uploader: second.created_by)

        expect(held_by_second).not_to eq(held_by_first)
        expect(held_by_second.holder).to eq(second.resourceable)
      end

      it "makes a PDF blob a PDF stored file" do
        resource = create(:resource)
        blob = blob_from_before(fixture_bytes("sample.pdf"), filename: "report.pdf", content_type: "application/pdf")

        stored_file = StoredFile.rehome_blob!(blob, holder: resource.resourceable, uploader: resource.created_by)

        expect(stored_file).to have_attributes(kind: "pdf", state: "processing")
        expect(stored_file.upload.content_type).to eq("application/pdf")
      end

      it "refuses a blob that is neither an image nor a PDF, and makes no stored file" do
        resource = create(:resource)
        blob = blob_from_before("notes", filename: "notes.txt", content_type: "text/plain")

        expect { StoredFile.rehome_blob!(blob, holder: resource.resourceable, uploader: resource.created_by) }
          .to raise_error(StoredFile::Rehoming::NotRehomable)
        expect(StoredFile.count).to eq(0)
      end

      it "refuses an SVG blob, which stored files do not take from a document yet" do
        resource = create(:resource)
        blob = blob_from_before("<svg xmlns='http://www.w3.org/2000/svg'/>", filename: "mark.svg", content_type: "image/svg+xml")

        expect { StoredFile.rehome_blob!(blob, holder: resource.resourceable, uploader: resource.created_by) }
          .to raise_error(StoredFile::Rehoming::NotRehomable)
      end

      it "keeps the blob's own name as the file's filename detail" do
        resource = create(:resource)

        stored_file = StoredFile.rehome_blob!(blob_from_before(filename: "chart.jpg"), holder: resource.resourceable, uploader: resource.created_by)

        expect(stored_file.reload.details).to include("filename" => "chart.jpg")
      end
    end
  end
end
