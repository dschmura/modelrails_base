require "rails_helper"

RSpec.describe StoredFile::Details do
  def extract(name = "details.jpg", filename: name)
    File.open(Rails.root.join("spec/fixtures/files/stored_files", name), "rb") { |io| described_class.extract(io, filename: filename) }
  end

  describe ".extract" do
    it "reads the date with its offset, the GPS position and the title from a photo" do
      details = extract

      expect(details).to include("taken_at" => "2024-06-15T14:30:00+02:00", "gps_latitude" => 12.5,
                                 "gps_longitude" => 34.5, "title" => "Harbour at dusk")
    end

    it "reads the descriptive fields a photo carries" do
      details = extract

      expect(details).to include("orientation" => 6, "description" => "Boats in a harbour", "author" => "Test Author",
                                 "copyright" => "Test Copyright", "keywords" => %w[harbour boats], "width" => 1600, "height" => 1200)
    end

    it "keeps only fields it names" do
      details = extract

      expect(details.keys - described_class::FIELDS).to eq([])
    end

    it "never keeps the camera, the lens, the owner or any serial number" do
      details = extract

      expect(details.values.flatten.map(&:to_s)).not_to include("TestCam", "TestModel", "SN-0001", "LSN-0001", "Test Owner")
    end

    it "keeps the original file name as a detail" do
      expect(extract(filename: "holiday.jpg")["filename"]).to eq("holiday.jpg")
    end

    it "keeps the file name and size, and no descriptive field, from a file without metadata" do
      bytes = Vips::Image.black(4, 4).write_to_buffer(".png")

      details = described_class.extract(StringIO.new(bytes), filename: "blank.png")

      expect(details).to include("filename" => "blank.png", "width" => 4, "height" => 4)
      expect(details.keys & %w[taken_at title description author keywords gps_latitude]).to eq([])
    end

    it "records nothing, without raising, when exiftool is missing" do
      allow(Open3).to receive(:capture2).and_raise(Errno::ENOENT)

      expect(extract).to eq({})
    end

    it "records nothing, without raising, for bytes exiftool cannot read" do
      details = described_class.extract(StringIO.new("not an image"), filename: "x.jpg")

      expect(details).to eq({})
    end

    it "asks the cell, and never runs exiftool here, when the cell is on" do
      allow(StoredFiles::HotCell::Details::Exiftool).to receive_messages(enabled?: true, perform_in_hotcell: { "File:MIMEType": "image/jpeg", "File:ImageWidth": 10, "IFD0:Artist": "Cell Author" })
      allow(Open3).to receive(:capture2)

      details = extract

      expect(details).to eq("author" => "Cell Author", "width" => 10, "filename" => "details.jpg")
      expect(Open3).not_to have_received(:capture2)
    end

    it "sends the cell the file and nothing else, since the cell owns which tags it reads" do
      allow(StoredFiles::HotCell::Details::Exiftool).to receive_messages(enabled?: true, perform_in_hotcell: {})

      extract

      expect(StoredFiles::HotCell::Details::Exiftool).to have_received(:perform_in_hotcell).with([ an_instance_of(File) ], [])
    end

    it "records nothing, without raising, when the cell fails" do
      allow(StoredFiles::HotCell::Details::Exiftool).to receive(:enabled?).and_return(true)
      allow(StoredFiles::HotCell::Details::Exiftool).to receive(:perform_in_hotcell).and_raise(HotCell::TransientFailure)

      expect(extract).to eq({})
    end
  end
end
