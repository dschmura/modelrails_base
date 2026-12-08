require "rails_helper"

RSpec.describe StoredFile::ProcessJob do
  def fixture_path(name) = Rails.root.join("spec/fixtures/files/stored_files", name)

  def processing_upload(name = "gps.jpg", content_type: "image/jpeg", **attributes)
    stored_file = create(:stored_file, **attributes)
    stored_file.upload.attach(io: File.open(fixture_path(name), "rb"), filename: "upload", content_type:)
    [ stored_file, stored_file.begin_processing! ]
  end

  it "makes a waiting upload ready" do
    stored_file, revision = processing_upload

    described_class.perform_now(stored_file, revision)

    stored_file.reload
    aggregate_failures do
      expect(stored_file.state).to eq("ready")
      expect(stored_file.file.filename.to_s).to eq("file.jpg")
      expect(stored_file.original.filename.to_s).to eq("original")
      expect(StoredFile::Original.decrypt(stored_file.original.download, stored_file_id: stored_file.id)).to eq(File.binread(fixture_path("gps.jpg")))
      expect(stored_file.upload).not_to be_attached
      expect(stored_file.details).to be_present
    end
  end

  it "records the cleaned size and what the original was sealed as" do
    stored_file, revision = processing_upload

    described_class.perform_now(stored_file, revision)

    stored_file.reload
    expect([ stored_file.width, stored_file.height ]).to eq([ 1200, 1600 ])
    expect(stored_file.original_content_type).to eq("image/jpeg")
    expect(stored_file.original_key_fingerprint).to eq(StoredFile::Original.fingerprint(StoredFile::Original.key))
  end

  it "keeps a PNG with transparency as file.png" do
    stored_file, revision = processing_upload("alpha.png", content_type: "image/png")

    described_class.perform_now(stored_file, revision)

    expect(stored_file.reload.file.filename.to_s).to eq("file.png")
  end

  it "adds what the file says to the original name its details already hold" do
    stored_file, revision = processing_upload("details.jpg", details: { "filename" => "harbour.jpg" })

    described_class.perform_now(stored_file, revision)

    expect(stored_file.reload.details).to include("filename" => "harbour.jpg", "title" => "Harbour at dusk")
  end
end
