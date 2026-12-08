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
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("PATH").and_return("")

      expect(extract).to eq({})
    end

    it "records nothing, without raising, for bytes exiftool cannot read" do
      details = described_class.extract(StringIO.new("not an image"), filename: "x.jpg")

      expect(details).to eq({})
    end
  end
end
