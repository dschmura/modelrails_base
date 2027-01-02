require "rails_helper"

RSpec.describe StoredFile::PdfPhotos do
  include QpdfHelpers
  include StoredFileFixtures

  def stream(dictionary, bytes) = "<< #{dictionary} /Length #{bytes.bytesize} >> stream\n".b + bytes.b + "\nendstream".b

  def pdf_from(*objects)
    body = objects.each_with_index.map { |object, index| "#{index + 1} 0 obj ".b + object.b + " endobj\n".b }.join
    qpdf("%PDF-1.7\n".b + body + "trailer << /Size #{objects.size + 1} /Root 1 0 R >>\n%%EOF\n")
  end

  def pdf_showing(bytes, filter: "/DCTDecode", objects: [])
    pdf_from(
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [ 3 0 R ] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 400 300 ] /Resources << /XObject << /Photo 4 0 R >> >> /Contents 5 0 R >>",
      stream("/Type /XObject /Subtype /Image /Width 1600 /Height 1200 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter #{filter}", bytes),
      stream("", "q 400 0 0 300 0 0 cm /Photo Do Q"),
      *objects
    )
  end

  def clean(pdf) = StoredFile::PdfCleaning.clean(StringIO.new(pdf)).bytes

  # The photo's own bytes, as a reader's tool takes them out of the PDF, with any other filter undone.
  def photo_in(pdf)
    structure = JSON.parse(qpdf("--json-output=2", "--json-stream-data=inline", "--decode-level=none", pdf))["qpdf"].last
    photo = structure.values.filter_map { it["stream"] }.find { it.dig("dict", "/Subtype") == "/Image" }
    bytes = Base64.decode64(photo["data"])
    Array(photo.dig("dict", "/Filter")).first == "/FlateDecode" ? inflated(bytes) : bytes
  end

  # All a PDF reader gets, which passes over a wrong checksum and whatever follows the compressed bytes.
  def inflated(bytes)
    inflater = Zlib::Inflate.new
    begin
      inflater << bytes
    rescue Zlib::DataError
      nil
    end
    inflater.flush_next_out.byteslice(0, inflater.total_out)
  end

  def wrong_checksum(photo) = Zlib.deflate(photo).byteslice(0...-4) + "\0\0\0\0".b

  def details_of(bytes)
    JSON.parse(Open3.capture2("exiftool", "-j", "-n", "-G1", "-", stdin_data: bytes, binmode: true).first).first.keys.grep(/\A(IFD|ExifIFD|GPS|XMP|IPTC|File:Comment|Photoshop|MPF)/i)
  end

  def pixels_of(jpeg) = Vips::Image.new_from_buffer(jpeg, "").write_to_memory

  def segment(marker, bytes) = [ 0xFF, marker, bytes.bytesize + 2 ].pack("CCn") + bytes.b

  def jpeg_with(*segments) = fixture_bytes("gps.jpg").b.then { it.byteslice(0, 2) + segments.join + it.byteslice(2..) }

  def ascii85(bytes)
    groups = bytes.b.scan(/.{1,4}/mn).map do |group|
      next "z" if group == "\0\0\0\0".b

      group.ljust(4, "\0").unpack1("N").digits(85).then { it + [ 0 ] * (5 - it.size) }.reverse.map { (it + 33).chr }.join[0, group.bytesize + 1]
    end
    "#{groups.join}~>"
  end

  def refusal_of(pdf)
    clean(pdf)
    nil
  rescue StoredFile::Cleaning::Refused => refused
    refused.reason
  end

  describe "a photo in a PDF" do
    it "loses where it was taken and its camera, and keeps every pixel" do
      photo = fixture_bytes("gps.jpg")

      cleaned = photo_in(clean(pdf_showing(photo)))

      expect(details_of(photo)).to include(a_string_starting_with("GPS"))
      expect(details_of(cleaned)).to be_empty
      expect(pixels_of(cleaned)).to eq(pixels_of(photo))
      expect(cleaned.bytesize).to eq(photo.bytesize)
    end

    it "loses a comment, IPTC and any other program's segment, and keeps the two that say how its colours are stored" do
      adobe, profile = "Adobe\0d\0\0\0\0\1".b, "ICC_PROFILE\0\1\1colours".b
      photo = jpeg_with(segment(0xE0, "JFIF\0\1\1\0\0\1\0\1\0\0"), segment(0xFE, "by A. Writer"), segment(0xED, "Photoshop 3.0\0A. Writer"),
                        segment(0xEB, "A. Writer"), segment(0xE2, profile), segment(0xEE, adobe))

      cleaned = photo_in(clean(pdf_showing(photo)))

      expect(photo).to include("A. Writer")
      expect(cleaned).not_to include("A. Writer")
      expect(cleaned).to include("JFIF\0".b, profile, adobe)
    end

    it "loses the second photo a phone adds after the first one ends" do
      photo = fixture_bytes("gps.jpg") * 2

      cleaned = photo_in(clean(pdf_showing(photo)))

      expect(cleaned.scan("Exif\0".b)).to be_empty
      expect(pixels_of(cleaned)).to eq(pixels_of(fixture_bytes("gps.jpg")))
    end

    it "loses them when it is compressed again, or written as text, or its filter is an object of its own" do
      photo = fixture_bytes("gps.jpg")
      hex = photo.unpack1("H*").scan(/.{1,80}/).join("\n") + ">"
      pdfs = [
        pdf_showing(Zlib.deflate(photo), filter: "[ /FlateDecode /DCTDecode ]"),
        pdf_showing(hex, filter: "[ /ASCIIHexDecode /DCTDecode ]"),
        pdf_showing(ascii85(photo), filter: "[ /ASCII85Decode /DCTDecode ]"),
        pdf_showing(photo, filter: "6 0 R", objects: [ "[ 7 0 R ]", "/DCTDecode" ])
      ]

      cleaned = pdfs.map { photo_in(clean(it)) }

      expect(cleaned.flat_map { details_of(it) }).to be_empty
      expect(cleaned.map { pixels_of(it) }).to all(eq(pixels_of(photo)))
    end

    it "loses what a JPEG 2000 photo says about itself, and keeps its picture" do
      box = ->(type, bytes) { [ bytes.bytesize + 8 ].pack("N") + type + bytes.b }
      long = [ 1 ].pack("N") + "xml " + [ 25 ].pack("Q>") + "A. Writer"
      photo = box.("jP  ", "\r\n\x87\n") + long + box.("ftyp", "jp2 \0\0\0\0jp2 ") + box.("xml ", "<x>A. Writer</x>") +
              box.("uuid", "JpgTiffExif->JP2A. Writer") + box.("jp2c", "the picture")

      cleaned = photo_in(clean(pdf_showing(photo, filter: "/JPXDecode")))

      expect(cleaned).not_to include("A. Writer")
      expect(cleaned).to end_with(box.("jp2c", "the picture"))
      expect(cleaned).to include("free" + [ 25 ].pack("Q>"), "ftyp")
      expect(cleaned.bytesize).to eq(photo.bytesize)
    end

    it "loses every box of a JPEG 2000 photo that doesn't draw it, whatever holds the box" do
      box = ->(type, bytes) { [ bytes.bytesize + 8 ].pack("N") + type + bytes.b }
      header = box.("jp2h", box.("ihdr", "size") + box.("xml ", "A. Writer") + box.("colr", "colours"))
      photo = box.("jP  ", "\r\n\x87\n") + box.("ftyp", "jpx ") + header + box.("asoc", box.("lbl ", "A. Writer") + box.("xml ", "A. Writer")) +
              box.("uinf", box.("url ", "A. Writer")) + box.("jp2i", "A. Writer") + box.("jp2c", "the picture")

      cleaned = photo_in(clean(pdf_showing(photo, filter: "/JPXDecode")))

      expect(cleaned).not_to include("A. Writer")
      expect(cleaned).to include(box.("ihdr", "size"), box.("colr", "colours"), box.("ftyp", "jpx "))
      expect(cleaned).to end_with(box.("jp2c", "the picture"))
      expect(cleaned.bytesize).to eq(photo.bytesize)
    end

    it "blanks a JPEG 2000 photo that is written as text" do
      box = ->(type, bytes) { [ bytes.bytesize + 8 ].pack("N") + type + bytes.b }
      photo = box.("jP  ", "\r\n\x87\n") + box.("xml ", "A. Writer") + box.("jp2c", "the picture")
      pdfs = [ pdf_showing(photo.unpack1("H*") + ">", filter: "[ /ASCIIHexDecode /JPXDecode ]"), pdf_showing(ascii85(photo), filter: "[ /ASCII85Decode /JPXDecode ]") ]

      cleaned = pdfs.map { photo_in(clean(it)) }

      expect(cleaned).to all(start_with(box.("jP  ", "\r\n\x87\n")).and(end_with(box.("jp2c", "the picture"))))
      expect(cleaned.join).not_to include("A. Writer")
    end

    it "blanks a compressed JPEG 2000 photo, whatever follows its compressed bytes" do
      box = ->(type, bytes) { [ bytes.bytesize + 8 ].pack("N") + type + bytes.b }
      photo = box.("jP  ", "\r\n\x87\n") + box.("ftyp", "jpx ") + box.("xml ", "A. Writer" + Random.new(1).bytes(500)) + box.("jp2c", "the picture")

      cleaned = photo_in(clean(pdf_showing(Zlib.deflate(photo) + "\r\n", filter: "[ /FlateDecode /JPXDecode ]")))

      expect(cleaned).not_to include("A. Writer")
      expect(cleaned).to end_with(box.("jp2c", "the picture"))
    end

    it "leaves a JPEG 2000 picture that comes without boxes as it is" do
      picture = "\xFF\x4F\xFF\x51\0\x29the picture".b

      expect(photo_in(clean(pdf_showing(picture, filter: "/JPXDecode")))).to eq(picture)
    end

    it "loses them in a PDF that carries owner restrictions" do
      restricted = qpdf("--encrypt", "", "owner", "256", "--modify=none", "--", pdf_showing(fixture_bytes("gps.jpg")))

      cleaned = photo_in(clean(restricted))

      expect(details_of(cleaned)).to be_empty
      expect(pixels_of(cleaned)).to eq(pixels_of(fixture_bytes("gps.jpg")))
    end

    it "loses the metadata the PDF keeps beside it" do
      pdf = pdf_showing(fixture_bytes("gps.jpg"), filter: "/DCTDecode /Metadata 6 0 R", objects: [ stream("/Type /Metadata /Subtype /XML", "A. Writer") ])

      cleaned = qpdf("--qdf", clean(pdf))

      expect(qpdf("--qdf", pdf)).to include("/Metadata", "A. Writer")
      expect(cleaned).not_to include("/Metadata")
      expect(cleaned).not_to include("A. Writer")
    end

    it "is still shown when it is cut short or is no photo at all, as before" do
      short = fixture_bytes("gps.jpg").byteslice(0...-2000)

      expect(details_of(photo_in(clean(pdf_showing(short))))).to be_empty
      expect(photo_in(clean(pdf_showing("not a photo")))).to eq("not a photo")
    end

    it "loses where a small photo was taken when its compressed bytes have a wrong checksum" do
      photo = Vips::Image.new_from_buffer(fixture_bytes("gps.jpg"), "").resize(0.01).jpegsave_buffer(keep: :all)

      cleaned = photo_in(clean(pdf_showing(wrong_checksum(photo), filter: "[ /FlateDecode /DCTDecode ]")))

      expect(details_of(photo)).to include(a_string_starting_with("GPS"))
      expect(details_of(cleaned)).to be_empty
    end

    it "keeps all of a larger photo's picture when its compressed bytes have a wrong checksum" do
      photo = fixture_bytes("gps.jpg")

      cleaned = photo_in(clean(pdf_showing(wrong_checksum(photo), filter: "[ /FlateDecode /DCTDecode ]")))

      expect(details_of(cleaned)).to be_empty
      expect(cleaned.bytesize).to eq(photo.bytesize)
      expect(pixels_of(cleaned) == pixels_of(photo)).to be(true)
    end

    it "refuses a PDF whose photo is in a wrapping it can't open" do
      expect(refusal_of(pdf_showing("x" * 40, filter: "[ /LZWDecode /DCTDecode ]"))).to eq(:not_cleaned)
    end

    it "refuses a small PDF whose photo unpacks to an enormous one" do
      digits = pdf_showing(Zlib.deflate("!" * 34_000_000), filter: "[ /FlateDecode /ASCII85Decode /DCTDecode ]")

      expect(digits.bytesize).to be < 50_000
      expect(refusal_of(digits)).to eq(:not_cleaned)
    end

    it "refuses a PDF whose photos together unpack to far more than the PDF" do
      stub_const("#{described_class}::SPARE_BYTES", 1_000_000)
      wrapped = Zlib.deflate("\0" * 400_000)
      others = Array.new(2) { stream("/Type /XObject /Subtype /Image /Filter [ /FlateDecode /DCTDecode ]", wrapped) }
      one = pdf_showing(wrapped, filter: "[ /FlateDecode /DCTDecode ]")
      three = pdf_showing(wrapped, filter: "[ /FlateDecode /DCTDecode ] /Others [ 6 0 R 7 0 R ]", objects: others)

      refusals = [ one, three ].map { refusal_of(it) }

      expect(refusals).to eq([ nil, :not_cleaned ])
    end

    it "refuses a small PDF whose photo is millions of tiny segments" do
      segments = pdf_showing(Zlib.deflate("\xFF\xD8".b + ("\xFF\xE1\0\x03a".b * 3_000_000)), filter: "[ /FlateDecode /DCTDecode ]")

      expect(segments.bytesize).to be < 50_000
      expect(refusal_of(segments)).to eq(:not_cleaned)
    end

    it "takes a photo in eight filters, and refuses one in a thousand or with a thousand settings" do
      photo = fixture_bytes("gps.jpg")
      eight = pdf_showing(7.times.reduce(photo) { |bytes, _| Zlib.deflate(bytes) }, filter: "[ #{"/FlateDecode " * 7} /DCTDecode ]")
      filters = pdf_showing("41>", filter: "[ #{"/AHx " * 1_000} /DCTDecode ]")
      settings = pdf_showing(Zlib.deflate(photo), filter: "[ /FlateDecode /DCTDecode ] /DecodeParms [ #{"null " * 1_000} ]")

      expect([ eight, filters, settings ].map { refusal_of(it) }).to eq([ nil, :not_cleaned, :not_cleaned ])
    end

    it "compresses a photo again in seconds, even one made to be slow" do
      letters = Random.new(1).bytes(3_000_000).tr("\x00-\x7F".b, "a").tr("\x80-\xFF".b, "b")
      pdf = pdf_showing(Zlib.deflate("\xFF\xD8".b + segment(0xE1, "A. Writer") + letters + "\xFF\xD9".b), filter: "[ /FlateDecode /DCTDecode ]")

      expect { Timeout.timeout(6) { clean(pdf) } }.not_to raise_error
    end

    # Bytes no filter can shrink, as a real photo's are.
    def large_photo(size) = jpeg_with.byteslice(0...-2) + Random.new(1).bytes(size).delete("\xFF".b) + "\xFF\xD9".b

    it "keeps a wrapped photo of more than 16 MB when it is about that large in the PDF too" do
      pdf = pdf_showing(Zlib.deflate(large_photo(20_000_000), Zlib::BEST_SPEED), filter: "[ /FlateDecode /DCTDecode ]")

      expect(details_of(photo_in(clean(pdf)))).to be_empty
    end

    # A job's worker has other threads, and each of them can break into the work.
    def while_interrupted
      worker = Thread.current
      others = Thread.new { loop { worker.wakeup && sleep(0.0002) } }
      yield
    ensure
      others.kill.join
    end

    it "keeps all of a wrapped photo while other threads are busy" do
      photo = large_photo(15_000_000)
      pdf = pdf_showing(Zlib.deflate(photo), filter: "[ /FlateDecode /DCTDecode ]")

      cleaned = photo_in(while_interrupted { clean(pdf) })

      expect(cleaned.byteslice(-1_000..) == photo.byteslice(-1_000..)).to be(true)
      expect(details_of(cleaned)).to be_empty
    end

    it "counts a photo in two wrappings once towards what the PDF may unpack to" do
      stub_const("#{described_class}::SPARE_BYTES", 40_000)
      pdf = pdf_showing(Zlib.deflate(ascii85(large_photo(100_000))), filter: "[ /FlateDecode /ASCII85Decode /DCTDecode ]")

      expect(details_of(photo_in(clean(pdf)))).to be_empty
    end

    it "keeps a photo with a phone's video after its picture, which is blanked and leaves its space empty" do
      stub_const("#{described_class}::SPARE_BYTES", 60_000)
      photo = fixture_bytes("gps.jpg") + Random.new(1).bytes(200_000)

      cleaned = photo_in(clean(pdf_showing(Zlib.deflate(photo), filter: "[ /FlateDecode /DCTDecode ]")))

      expect(details_of(cleaned)).to be_empty
      expect(cleaned.bytesize).to eq(photo.bytesize)
    end

    it "measures what the photos unpack to against the PDF as it came, when a large part of it is dropped" do
      stub_const("#{described_class}::SPARE_BYTES", 60_000)
      photo = Zlib.deflate(jpeg_with(*Array.new(3) { segment(0xE1, "A. Writer" * 7_000) }))
      dropped = stream("", Random.new(1).bytes(200_000))
      pdf = pdf_showing(photo, filter: "[ /FlateDecode /DCTDecode ] /PieceInfo << /Data 6 0 R >>", objects: [ dropped ])

      expect(details_of(photo_in(clean(pdf)))).to be_empty
    end

    it "refuses a PDF whose photos take too long to read" do
      pdf = pdf_showing(fixture_bytes("gps.jpg"))
      stub_const("#{described_class}::DEADLINE", -1)

      expect(refusal_of(pdf)).to eq(:not_cleaned)
    end

    it "keeps a photo compressed that came compressed, so the PDF stays small" do
      photo = jpeg_with(*Array.new(40) { segment(0xE1, "A. Writer" * 7_000) })
      pdf = pdf_showing(Zlib.deflate(photo), filter: "[ /FlateDecode /DCTDecode ]")

      cleaned = clean(pdf)

      expect(photo.bytesize).to be > 2_000_000
      expect(cleaned.bytesize).to be < 50_000
      expect(photo_in(cleaned)).not_to include("A. Writer")
      expect(pixels_of(photo_in(cleaned))).to eq(pixels_of(photo))
    end

    it "refuses a PDF whose photo's wrapping also changes its bytes, which it doesn't undo" do
      rows = fixture_bytes("gps.jpg").b.scan(/.{1,100}/mn).map { "\0".b + it }.join
      pdf = pdf_showing(Zlib.deflate(rows), filter: "[ /FlateDecode /DCTDecode ] /DecodeParms [ << /Predictor 15 /Columns 100 >> null ]")

      expect(refusal_of(pdf)).to eq(:not_cleaned)
    end

    it "refuses a PDF whose photo still carries its details once rewritten" do
      allow(described_class).to receive(:blank!)

      expect(refusal_of(pdf_showing(fixture_bytes("gps.jpg")))).to eq(:not_cleaned)
    end
  end
end
