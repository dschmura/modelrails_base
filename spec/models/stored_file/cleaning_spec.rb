require "rails_helper"

RSpec.describe StoredFile::Cleaning do
  def fixture_bytes(name) = File.binread(Rails.root.join("spec/fixtures/files/stored_files", name))

  def small_png(**saver_options)
    image = Vips::Image.xyz(8, 8).extract_band(0).cast(:uchar)
    image.bandjoin([ image, image ]).write_to_buffer(".png", **saver_options)
  end

  def png_chunks(bytes)
    position = 8
    chunks = []
    while position < bytes.bytesize
      length, type = bytes.byteslice(position, 8).unpack("Na4")
      chunks << [ type, bytes.byteslice(position, 12 + length) ]
      position += 12 + length
    end
    chunks
  end

  def png_with_profile(profile)
    chunks = png_chunks(small_png(profile: profile)).select { |type, _| %w[IHDR iCCP IDAT IEND].include?(type) }

    "\x89PNG\r\n\x1A\n".b + chunks.map(&:last).join
  end

  describe ".metadata_free?" do
    it "is false for a JPEG that carries EXIF" do
      expect(described_class.metadata_free?(fixture_bytes("gps.jpg"), "image/jpeg")).to be(false)
    end

    it "is true for a JPEG without APP1 or APP13 segments" do
      bytes = Vips::Image.new_from_buffer(fixture_bytes("gps.jpg"), "").write_to_buffer(".jpg", strip: true)

      expect(described_class.metadata_free?(bytes, "image/jpeg")).to be(true)
    end

    it "is false for bytes that are not a JPEG" do
      expect(described_class.metadata_free?("not an image", "image/jpeg")).to be(false)
    end

    it "is false for a PNG with a text chunk" do
      expect(described_class.metadata_free?(fixture_bytes("alpha.png"), "image/png")).to be(false)
    end

    it "is true for a PNG with no ancillary metadata chunks" do
      expect(described_class.metadata_free?(small_png(strip: true), "image/png")).to be(true)
    end

    it "is true for a PNG whose only profile is sRGB" do
      expect(described_class.metadata_free?(png_with_profile("srgb"), "image/png")).to be(true)
    end

    it "is false for a PNG with another colour profile" do
      expect(described_class.metadata_free?(png_with_profile("cmyk"), "image/png")).to be(false)
    end

    it "is false for a content type it cannot read segments of" do
      expect(described_class.metadata_free?(small_png(strip: true), "image/gif")).to be(false)
    end
  end
end
