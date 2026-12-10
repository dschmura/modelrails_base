require "rails_helper"

RSpec.describe StoredFile do
  def held_by_user_with_limits(limits)
    holder = create(:user)
    allow(holder).to receive(:stored_file_limits).and_return(limits)
    create(:stored_file, uploader: holder, holder: holder)
  end

  describe "#limit_for" do
    it "is the kind's ceiling for a file nobody holds yet" do
      stored_file = create(:stored_file)

      expect(stored_file.limit_for(:size)).to eq(20.megabytes)
    end

    it "is the ceiling of a PDF's own kind" do
      stored_file = create(:stored_file, kind: "pdf")

      expect(stored_file.limit_for(:size)).to eq(50.megabytes)
    end

    it "is the holder's lower limit for that kind" do
      stored_file = held_by_user_with_limits(image: { size: 5.megabytes })

      expect(stored_file.limit_for(:size)).to eq(5.megabytes)
    end

    it "keeps the ceiling when the holder's limit is higher" do
      stored_file = held_by_user_with_limits(image: { size: 100.megabytes })

      expect(stored_file.limit_for(:size)).to eq(20.megabytes)
    end

    it "keeps the ceiling when the holder limits another kind" do
      stored_file = held_by_user_with_limits(pdf: { size: 1.megabyte })

      expect(stored_file.limit_for(:size)).to eq(20.megabytes)
    end
  end

  describe "#begin_processing!" do
    it "moves a waiting file to processing and answers its revision" do
      stored_file = create(:stored_file, revision: 3)

      revision = stored_file.begin_processing!

      expect([ stored_file.reload.state, revision ]).to eq([ "processing", 3 ])
    end

    it "refuses a file that is no longer waiting" do
      stored_file = create(:stored_file, state: "ready")

      expect { stored_file.begin_processing! }.to raise_error(StoredFile::NotWaiting)
      expect(stored_file.reload.state).to eq("ready")
    end
  end

  describe "#bump_revision!" do
    it "moves the revision on in the database" do
      stored_file = create(:stored_file, revision: 3)

      stored_file.bump_revision!

      expect(stored_file.reload.revision).to eq(4)
    end
  end

  describe ".stuck" do
    it "is the files left processing for more than 30 minutes" do
      stuck = travel_to(31.minutes.ago) { create(:stored_file, state: "processing") }
      travel_to(29.minutes.ago) { create(:stored_file, state: "processing") }
      travel_to(31.minutes.ago) { create(:stored_file, state: "waiting") }

      expect(described_class.stuck).to contain_exactly(stuck)
    end
  end

  describe "#fail_stuck!" do
    def processing_upload
      stored_file = create(:stored_file)
      stored_file.upload.attach(io: StringIO.new("raw"), filename: "upload", content_type: "image/jpeg")
      stored_file.begin_processing!
      stored_file
    end

    it "fails a file still processing at that revision and purges its raw upload" do
      stored_file = processing_upload

      stored_file.fail_stuck!(stored_file.reload.revision)

      stored_file.reload
      expect([ stored_file.state, stored_file.failure, stored_file.upload.attached? ]).to eq([ "failed", "stuck", false ])
    end

    it "leaves a file whose revision moved on" do
      stored_file = processing_upload
      read = stored_file.reload.revision
      stored_file.bump_revision!

      stored_file.fail_stuck!(read)

      expect([ stored_file.reload.state, stored_file.upload.attached? ]).to eq([ "processing", true ])
    end

    it "leaves a file that is already ready" do
      stored_file = processing_upload
      StoredFile.where(id: stored_file.id).update_all(state: "ready")

      stored_file.fail_stuck!(stored_file.reload.revision)

      expect(stored_file.reload.state).to eq("ready")
    end
  end

  describe "the holder's refresh when processing concludes" do
    include StoredFileFixtures

    def processing_in(holder)
      stored_file = create(:stored_file, holder:)
      stored_file.upload.attach(io: StringIO.new(fixture_bytes("gps.jpg")), filename: "upload", content_type: "image/jpeg")
      [ stored_file, stored_file.begin_processing! ]
    end

    it "refreshes the document holding a file made ready, once" do
      document = create(:document)
      stored_file, revision = processing_in(document)

      expect { stored_file.process(revision) }.to have_broadcasted_to(document.to_gid_param).exactly(:once)
    end

    it "refreshes the document holding a file that fails, once" do
      document = create(:document)
      stored_file, revision = processing_in(document)

      expect { stored_file.fail_stuck!(revision) }.to have_broadcasted_to(document.to_gid_param).exactly(:once)
    end

    it "refreshes no other document" do
      other = create(:document)
      stored_file, revision = processing_in(create(:document))

      expect { stored_file.process(revision) }.not_to have_broadcasted_to(other.to_gid_param)
    end

    it "refreshes nothing when an edit moved the revision on while the file was being cleaned" do
      document = create(:document)
      stored_file, revision = processing_in(document)
      allow(StoredFile::Cleaning).to receive(:clean_image).and_wrap_original do |original, *args, **options|
        StoredFile.where(id: stored_file.id).update_all(revision: revision + 1)
        original.call(*args, **options)
      end

      expect { stored_file.process(revision) }.not_to have_broadcasted_to(document.to_gid_param)
    end

    it "refreshes nothing when a stale refusal writes nothing" do
      document = create(:document)
      stored_file, revision = processing_in(document)
      stored_file.bump_revision!

      expect { stored_file.fail_stuck!(revision) }.not_to have_broadcasted_to(document.to_gid_param)
    end

    it "refreshes nothing for a file no document holds yet" do
      stored_file, revision = processing_in(nil)
      allow(Turbo::StreamsChannel).to receive(:broadcast_refresh_to).and_call_original

      stored_file.process(revision)

      expect(Turbo::StreamsChannel).not_to have_received(:broadcast_refresh_to)
    end

    it "still makes the file ready when the refresh raises" do
      stored_file, revision = processing_in(create(:document))
      allow(Turbo::StreamsChannel).to receive(:broadcast_refresh_to).and_raise(RuntimeError, "cable down")

      stored_file.process(revision)

      expect([ stored_file.reload.state, stored_file.file.attached?, stored_file.upload.attached? ]).to eq([ "ready", true, false ])
    end
  end

  describe "#sized" do
    def ready_file(width, height)
      stored_file = create(:stored_file, state: "ready")
      bytes = Vips::Image.black(width, height).write_to_buffer(".jpg")
      stored_file.file.attach(io: StringIO.new(bytes), filename: "file.jpg", content_type: "image/jpeg")
      stored_file
    end

    it "fits the file within the width asked for, on both sides" do
      stored_file = ready_file(400, 900)

      image = stored_file.sized(320).processed.image

      expect(image.blob.open { |file| Vips::Image.new_from_file(file.path).then { |vips| [ vips.width, vips.height ] } }).to eq([ 142, 320 ])
    end

    it "refuses a width that is not one of the stored sizes" do
      stored_file = ready_file(400, 900)

      expect { stored_file.sized(300) }.to raise_error(ArgumentError)
    end
  end
end
