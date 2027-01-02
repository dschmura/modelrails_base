require "rails_helper"

RSpec.describe StoredFile::Cleaning do
  include StoredFileFixtures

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

    it "is false for a PNG whose profile chunk is empty" do
      empty_profile = "\x89PNG\r\n\x1A\n".b + [ 0 ].pack("N") + "iCCP" + [ Zlib.crc32("iCCP") ].pack("N") + "\0" * 12

      expect(described_class.metadata_free?(empty_profile, "image/png")).to be(false)
    end

    it "is false for a content type it cannot read segments of" do
      expect(described_class.metadata_free?(small_png(strip: true), "image/gif")).to be(false)
    end
  end

  describe ".drawn_png" do
    def chunk(type, data) = [ data.bytesize ].pack("N") + type.b + data.b + [ Zlib.crc32(type.b + data.b) ].pack("N")

    def header(width: 8, height: 8) = chunk("IHDR", [ width, height, 8, 2, 0, 0, 0 ].pack("NNCCCCC"))

    def pixels = chunk("IDAT", Zlib.deflate(("\0" + "\x50\x60\x70" * 8) * 8))

    def ending = chunk("IEND", "")

    def png(*chunks) = "\x89PNG\r\n\x1A\n".b + chunks.join

    def png_with(*chunks) = png(header, *chunks, pixels, ending)

    def drawn(bytes) = described_class.drawn_png(StringIO.new(bytes))

    # WebKit writes its colour space and size as EXIF: one IFD pointing at ColorSpace, width and height.
    def webkit_exif = [ "4d4d002a00000008000187690004000000010000001a000000000003a00100030000000100010000a00200040000000100000008a0030004000000010000000800000000" ].pack("H*")

    it "is the same bytes for a PNG that only draws" do
      bytes = png_with(chunk("sRGB", "\0"), chunk("gAMA", "\0\1\x86\xA0"), chunk("pHYs", "\0" * 9))

      expect(drawn(bytes)).to eq(bytes)
    end

    it "drops the EXIF a WebKit canvas writes, and keeps every drawing chunk as it was" do
      expect(drawn(png_with(chunk("sRGB", "\0"), chunk("eXIf", webkit_exif)))).to eq(png_with(chunk("sRGB", "\0")))
    end

    it "is nil for EXIF that turns the picture, in either byte order, or that can't be read" do
      big = "MM\0*\0\0\0\x08\0\1\x01\x12\0\3\0\0\0\1\0\6\0\0\0\0\0\0"
      little = "II*\0\x08\0\0\0\1\0\x12\x01\3\0\1\0\0\0\6\0\0\0\0\0\0\0"
      unreadable = [ "", "where it was taken", big.byteslice(0, 12), "MM\0*\0\0\xFF\xFF", big.sub("\0\3\0\0\0\1", "\0\4\0\0\0\1") ]

      expect([ big, little, *unreadable ].map { drawn(png_with(chunk("eXIf", it))) }).to all(be_nil)
    end

    it "copies a PNG whose EXIF says it is upright" do
      upright = "MM\0*\0\0\0\x08\0\1\x01\x12\0\3\0\0\0\1\0\1\0\0\0\0\0\0"

      expect(drawn(png_with(chunk("eXIf", upright)))).to eq(png_with)
    end

    it "gives up on a file cut into more chunks than a real picture has" do
      empty = chunk("IDAT", "")

      expect(drawn(png_with(empty * 9_997))).to eq(png_with(empty * 9_997))
      expect(drawn(png_with(empty * 9_998))).to be_nil
    end

    it "drops text, times, private chunks and anything after the picture" do
      extras = %w[tEXt zTXt iTXt tIME prVt].map { chunk(it, "where it was taken") }

      expect(drawn(png_with(*extras) + "where it was taken")).to eq(png_with)
    end

    it "is nil for a colour profile or space, an animation and a critical chunk it doesn't know" do
      answers = %w[iCCP cICP acTL fcTL fdAT PRVT].map { drawn(png_with(chunk(it, "x"))) }

      expect(answers).to all(be_nil)
    end

    it "is nil unless the header comes first, whole and once" do
      broken = [
        png(pixels, header, ending), png(pixels, ending), png(chunk("IHDR", "\0\0\0\x08"), pixels, ending), png_with(header),
        png(header(width: 0), pixels, ending)
      ]

      expect(broken.map { drawn(it) }).to all(be_nil)
    end

    it "is nil for a picture with no pixels, or more than the app takes" do
      allow(StoredFiles.config.image).to receive(:pixels).and_return(63)

      expect([ png(header, ending), png_with ].map { drawn(it) }).to all(be_nil)
    end

    it "is nil for a drawing chunk of the wrong length, or sent twice, which could carry anything" do
      padded = { "sRGB" => 1, "gAMA" => 4, "cHRM" => 32, "pHYs" => 9, "sBIT" => 4, "PLTE" => 768, "tRNS" => 256 }.map { |type, length| png_with(chunk(type, "x" * (length + 1))) }
      twice = png_with(chunk("sRGB", "\0"), chunk("sRGB", "\0"))

      expect([ *padded, twice ].map { drawn(it) }).to all(be_nil)
    end

    it "is nil for a damaged chunk, a file cut short, a length past its end, a JPEG and an empty file" do
      damaged = png_with.tap { |bytes| bytes.setbyte(45, bytes.getbyte(45) ^ 1) }
      overlong = png(header, [ 0x7FFFFFFF ].pack("N") + "IDAT", "x", ending)

      expect([ damaged, png_with.byteslice(0..-9), overlong, fixture_bytes("gps.jpg"), "" ].map { drawn(it) }).to all(be_nil)
    end
  end

  describe ".clean_image" do
    def clean_fixture(name)
      File.open(Rails.root.join("spec/fixtures/files/stored_files", name), "rb") do |file|
        described_class.clean_image(file)
      end
    end

    def read_back(cleaned) = Vips::Image.new_from_buffer(cleaned.bytes, "")

    it "strips GPS and camera make from a JPEG" do
      cleaned = clean_fixture("gps.jpg")
      tags = JSON.parse(Open3.capture2("exiftool", "-j", "-n", "-", stdin_data: cleaned.bytes, binmode: true).first).first

      expect(tags.keys & %w[GPSLatitude GPSLongitude Make Model]).to be_empty
      expect(described_class.metadata_free?(cleaned.bytes, "image/jpeg")).to be(true)
    end

    it "turns an orientation-6 photo upright" do
      cleaned = clean_fixture("gps.jpg")

      expect([ cleaned.width, cleaned.height ]).to eq([ 1200, 1600 ])
    end

    it "keeps transparency as PNG and drops text chunks" do
      cleaned = clean_fixture("alpha.png")

      expect([ cleaned.content_type, cleaned.extension ]).to eq([ "image/png", "png" ])
      expect(read_back(cleaned).has_alpha?).to be(true)
      expect(described_class.metadata_free?(cleaned.bytes, "image/png")).to be(true)
    end

    it "outputs a JPEG when there is no alpha" do
      cleaned = clean_fixture("gps.jpg")

      expect([ cleaned.content_type, cleaned.extension ]).to eq([ "image/jpeg", "jpg" ])
    end

    it "keeps the first frame of an animation" do
      cleaned = clean_fixture("two_frames.gif")
      image = read_back(cleaned)
      pages = image.get_typeof("n-pages").positive? ? image.get("n-pages") : 1

      expect(pages).to eq(1)
      expect(cleaned.height).to eq(48)
    end

    it "converts HEIC and AVIF to JPEG" do
      heic = clean_fixture("sample.heic")
      avif = clean_fixture("sample.avif")

      expect([ heic.content_type, avif.content_type ]).to eq([ "image/jpeg", "image/jpeg" ])
      expect([ heic.width, avif.width ]).to eq([ 64, 64 ])
    end

    it "converts to sRGB" do
      cmyk = Vips::Image.xyz(16, 16).extract_band(0).cast(:uchar).bandjoin_const([ 0, 0, 0 ]).copy(interpretation: :cmyk)
      cleaned = described_class.clean_image(StringIO.new(cmyk.write_to_buffer(".jpg")))

      expect(read_back(cleaned).interpretation).to eq(:srgb)
      expect(read_back(cleaned).bands).to eq(3)
    end

    # A muted red: with libvips's own Display P3 profile it is 217, 69, 52 in sRGB, and without a profile 200, 80, 60.
    def red(format, bands: [], **saver)
      pixel = Vips::Image.black(64, 64).new_from_image([ 200, 80, 60, *bands ]).cast(:uchar).copy(interpretation: :srgb)
      StringIO.new(pixel.write_to_buffer(format, **saver))
    end

    def pixel_of(cleaned) = read_back(cleaned).getpoint(32, 32)

    it "keeps a wide-gamut photo's colours once its profile is gone" do
      cleaned = described_class.clean_image(red(".jpg", Q: 100, profile: "p3"))

      expect(pixel_of(cleaned)).to match([ a_value_within(2).of(217), a_value_within(2).of(69), a_value_within(2).of(52) ])
      expect(read_back(cleaned).get_typeof("icc-profile-data")).to eq(0)
    end

    it "keeps a wide-gamut picture's colours and its transparency" do
      cleaned = described_class.clean_image(red(".png", bands: [ 128 ], profile: "p3"))

      expect(pixel_of(cleaned)).to match([ a_value_within(2).of(217), a_value_within(2).of(69), a_value_within(2).of(52), 128 ])
      expect(described_class.metadata_free?(cleaned.bytes, "image/png")).to be(true)
    end

    it "leaves the colours of a picture without a profile alone" do
      cleaned = described_class.clean_image(red(".png"))

      expect(pixel_of(cleaned)).to match([ a_value_within(2).of(200), a_value_within(2).of(80), a_value_within(2).of(60) ])
    end

    it "strips where a wide-gamut photo was taken" do
      tagged = Vips::Image.new_from_buffer(fixture_bytes("gps.jpg"), "").write_to_buffer(".jpg", profile: "p3")

      cleaned = described_class.clean_image(StringIO.new(tagged))

      expect(described_class.metadata_free?(tagged, "image/jpeg")).to be(false)
      expect(described_class.metadata_free?(cleaned.bytes, "image/jpeg")).to be(true)
    end

    it "caps the longest side at the configured longest side" do
      longest_side = StoredFiles.config.image.longest_side
      wide = Vips::Image.xyz(longest_side * 2, 40).extract_band(0).cast(:uchar).write_to_buffer(".png")
      cleaned = described_class.clean_image(StringIO.new(wide))

      expect([ cleaned.width, cleaned.height ]).to eq([ longest_side, 20 ])
    end

    it "refuses bytes that are not an allowed image" do
      pdf = StringIO.new("%PDF-1.7\n1 0 obj\n<< >>\nendobj\ntrailer\n<< /Root 1 0 R >>\n%%EOF\n")

      expect { described_class.clean_image(pdf) }.to raise_error(described_class::Refused) { |error|
        expect(error.reason).to eq(:not_allowed)
      }
    end

    it "refuses unrecognisable bytes" do
      noise = StringIO.new(Random.new(1).bytes(64))

      expect { described_class.clean_image(noise) }.to raise_error(described_class::Refused) { |error|
        expect(error.reason).to eq(:not_allowed)
      }
    end

    it "refuses an allowed type whose bytes will not decode" do
      truncated = StringIO.new(fixture_bytes("gps.jpg").byteslice(0, 40))

      expect { described_class.clean_image(truncated) }.to raise_error(described_class::Refused) { |error|
        expect(error.reason).to eq(:not_cleaned)
      }
    end

    it "refuses over 100 MP from the header before decoding" do
      allow(ActiveStorage.variant_transformer).to receive(:new).and_call_original

      expect { clean_fixture("big_header.png") }.to raise_error(described_class::Refused) { |error|
        expect(error.reason).to eq(:too_many_pixels)
      }
      expect(ActiveStorage.variant_transformer).not_to have_received(:new)
    end

    def with_cell_header(answer)
      cell = Class.new { def self.name = "ActiveStorage::HotCell::Client::Transformers::Image::Vips" }
      allow(ActiveStorage).to receive(:variant_transformer).and_return(cell)
      allow(StoredFiles::HotCell::Images::Header).to receive(:perform_in_hotcell).and_return(answer)
    end

    it "refuses when the cell's header read gives no size" do
      with_cell_header({})

      expect { clean_fixture("gps.jpg") }.to raise_error(described_class::Refused) { |error|
        expect(error.reason).to eq(:not_cleaned)
      }
      expect(StoredFiles::HotCell::Images::Header).to have_received(:perform_in_hotcell)
    end

    it "refuses when the cell's header read does not say whether there is alpha" do
      with_cell_header({ width: 16, height: 16 })

      expect { clean_fixture("gps.jpg") }.to raise_error(described_class::Refused) { |error|
        expect(error.reason).to eq(:not_cleaned)
      }
    end

    it "refuses rather than store raw under a transformer that cannot strip" do
      allow(ActiveStorage).to receive(:variant_transformer).and_return(Class.new)

      expect { clean_fixture("gps.jpg") }.to raise_error(described_class::Refused) { |error|
        expect(error.reason).to eq(:not_cleaned)
      }
    end

    it "refuses output that still carries metadata" do
      leaky = Class.new do
        def self.name = "ActiveStorage::Transformers::Vips"
        def self.new(*) = Object.new.tap { |transformer| transformer.define_singleton_method(:transform) { |_file, **, &block| File.open(Rails.root.join("spec/fixtures/files/stored_files/gps.jpg"), "rb", &block) } }
      end
      allow(ActiveStorage).to receive(:variant_transformer).and_return(leaky)

      expect { clean_fixture("gps.jpg") }.to raise_error(described_class::Refused) { |error|
        expect(error.reason).to eq(:not_cleaned)
      }
    end
  end
end
