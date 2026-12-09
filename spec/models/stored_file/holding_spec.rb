require "rails_helper"

RSpec.describe StoredFile do
  include ActiveJob::TestHelper
  include StoredFileFixtures

  def waiting_upload
    stored_file = create(:stored_file)
    stored_file.upload.attach(io: StringIO.new(fixture_bytes("gps.jpg")), filename: "upload", content_type: "image/jpeg")
    stored_file
  end

  describe "holding" do
    describe "#claim!" do
      it "makes a waiting, unheld file the holder's and processing" do
        stored_file = waiting_upload
        holder = create(:user)

        stored_file.claim!(holder:)

        expect(stored_file.reload).to have_attributes(holder:, state: "processing")
      end

      it "enqueues the job with the revision it claimed at" do
        stored_file = waiting_upload
        stored_file.update!(revision: 3)

        stored_file.claim!(holder: create(:user))

        expect(StoredFile::ProcessJob).to have_been_enqueued.with(stored_file, 3)
      end

      it "enqueues nothing, and changes nothing, when the surrounding transaction rolls back" do
        stored_file = waiting_upload

        StoredFile.transaction do
          stored_file.claim!(holder: create(:user))
          raise ActiveRecord::Rollback
        end

        expect(StoredFile::ProcessJob).not_to have_been_enqueued
        expect(stored_file.reload).to have_attributes(holder: nil, state: "waiting")
      end

      it "refuses a file another record already holds" do
        stored_file = waiting_upload
        first = create(:user)
        stored_file.claim!(holder: first)
        stored_file.update_column(:state, "waiting")

        expect { stored_file.claim!(holder: create(:user)) }.to raise_error(StoredFile::Holding::NotClaimable)
        expect(stored_file.reload.holder).to eq(first)
      end

      it "refuses a file that is not waiting" do
        stored_file = waiting_upload
        stored_file.update_column(:state, "failed")

        expect { stored_file.claim!(holder: create(:user)) }.to raise_error(StoredFile::Holding::NotClaimable)
        expect(stored_file.reload).to have_attributes(holder: nil, state: "failed")
      end
    end

    describe "#release!" do
      it "destroys the row" do
        stored_file = ready_stored_file

        stored_file.release!

        expect(StoredFile).not_to exist(stored_file.id)
      end

      it "purges its blobs, by the jobs Active Storage enqueues" do
        stored_file = ready_stored_file
        blobs = [ stored_file.file.blob, stored_file.original.blob ]

        stored_file.release!
        perform_enqueued_jobs(only: ActiveStorage::PurgeJob)

        expect(ActiveStorage::Blob.where(id: blobs.map(&:id))).to be_empty
      end
    end
  end
end
