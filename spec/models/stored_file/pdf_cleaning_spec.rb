require "rails_helper"

RSpec.describe StoredFile::PdfCleaning do
  include QpdfHelpers

  def pdf_from(*objects, trailer: "")
    body = objects.each_with_index.map { |object, index| "#{index + 1} 0 obj #{object} endobj\n" }.join
    source = "%PDF-1.7\n#{body}trailer << /Size #{objects.size + 1} /Root 1 0 R #{trailer} >>\n%%EOF\n"
    qpdf(source)
  end

  def plain_pdf
    pdf_from(
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [ 3 0 R ] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 200 200 ] /Resources << >> >>"
    )
  end

  def booby_trapped_pdf
    pdf_from(
      "<< /Type /Catalog /Pages 2 0 R /OpenAction 4 0 R /AA << /WC 4 0 R >> /Metadata 8 0 R " \
      "/Names << /JavaScript << /Names [ (go) 4 0 R ] >> /EmbeddedFiles << /Names [ (notes.txt) 5 0 R ] >> >> " \
      "/AcroForm << /Fields [ 9 0 R ] /XFA 7 0 R >> >>",
      "<< /Type /Pages /Kids [ 3 0 R ] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 200 200 ] /Resources << >> /AA << /O 4 0 R >> /Annots [ 9 0 R 10 0 R 11 0 R 12 0 R ] >>",
      "<< /S /JavaScript /JS (app.beep) >>",
      "<< /Type /Filespec /F (notes.txt) /EF << /F 6 0 R >> >>",
      "<< /Type /EmbeddedFile /Length 5 >> stream\nhello\nendstream",
      "<< /Length 5 >> stream\n<xdp>\nendstream",
      "<< /Type /Metadata /Subtype /XML /Length 5 >> stream\n<xmp>\nendstream",
      "<< /Type /Annot /Subtype /Widget /FT /Btn /T (send) /P 3 0 R /Rect [ 0 0 10 10 ] /A << /S /SubmitForm /F (https://example.com/submit) >> >>",
      "<< /Type /Annot /Subtype /Link /Rect [ 10 0 20 10 ] /A << /S /Launch /F (tool) >> /AA << /E << /S /ImportData /F (data.fdf) >> >> >>",
      "<< /Type /Annot /Subtype /FileAttachment /Rect [ 20 0 30 10 ] /FS 5 0 R >>",
      "<< /Type /Annot /Subtype /Link /Rect [ 30 0 40 10 ] /A << /S /URI /URI (https://example.com/) >> >>",
      "<< /Author (A. Writer) >>",
      trailer: "/Info 13 0 R"
    )
  end

  def pdf_with_annotations(*annotations, **options)
    references = annotations.each_index.map { "#{it + 4} 0 R" }.join(" ")
    pdf_from(
      "<< /Type /Catalog /Pages 2 0 R #{options[:catalog]} >>",
      "<< /Type /Pages /Kids [ 3 0 R ] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 200 200 ] /Resources << >> /Annots [ #{references} ] >>",
      *annotations, *options[:objects]
    )
  end

  def cleaned_annotations(bytes)
    cleaned = structure_of(described_class.clean(StringIO.new(bytes)).bytes)
    page = cleaned.values.filter_map { it["value"] }.find { it.is_a?(Hash) && it["/Type"] == "/Page" }
    page["/Annots"].map { cleaned.dig("obj:#{it}", "value") }
  end

  def structure_of(bytes)
    JSON.parse(qpdf("--json-output=2", "--json-stream-data=none", bytes))["qpdf"].last
  end

  def names_in(value)
    case value
    when Hash then value.flat_map { |key, inner| [ key, *names_in(inner) ] }
    when Array then value.flat_map { |inner| names_in(inner) }
    when String then value.start_with?("/") ? [ value ] : []
    else []
    end.uniq
  end

  def trailer_of(structure)
    structure.dig("trailer", "value")
  end

  def catalog_of(structure)
    structure.dig("obj:#{trailer_of(structure)["/Root"]}", "value")
  end

  def encrypted(bytes, user:)
    qpdf("--encrypt", user, "owner", "256", "--print=none", "--modify=none", "--", bytes)
  end

  def encrypted?(bytes)
    qpdf_status("--is-encrypted", bytes).zero?
  end

  def refusal_of(bytes)
    described_class.clean(StringIO.new(bytes))
    nil
  rescue StoredFile::Cleaning::Refused => refused
    refused.reason
  end

  describe ".clean" do
    it "refuses bytes that are not a PDF" do
      expect(refusal_of("just some text, not a document")).to eq(:not_allowed)
    end

    it "opens a PDF with an empty user password and hands it back without encryption or restrictions" do
      restricted = encrypted(plain_pdf, user: "")

      cleaned = described_class.clean(StringIO.new(restricted))

      expect(encrypted?(restricted)).to be(true)
      expect(encrypted?(cleaned.bytes)).to be(false)
      expect(cleaned).to have_attributes(content_type: "application/pdf", extension: "pdf", width: nil, height: nil)
    end

    it "refuses a PDF that needs a password to open" do
      locked = encrypted(plain_pdf, user: "secret")

      expect(refusal_of(locked)).to eq(:locked)
    end

    it "drops scripts, automatic actions, launches, form submission, attachments, XFA, document info and XMP" do
      trapped = structure_of(booby_trapped_pdf)
      dangerous = %w[/JavaScript /JS /OpenAction /AA /Launch /SubmitForm /ImportData /EmbeddedFiles /FileAttachment /XFA]

      cleaned = structure_of(described_class.clean(StringIO.new(booby_trapped_pdf)).bytes)

      expect(names_in(trapped)).to include(*dangerous)
      expect(trailer_of(trapped)).to include("/Info")
      expect(catalog_of(trapped)).to include("/Metadata")
      expect(names_in(cleaned) & dangerous).to be_empty
      expect(trailer_of(cleaned)).not_to include("/Info")
      expect(catalog_of(cleaned)).to include("/Pages")
      expect(catalog_of(cleaned)).not_to include("/Metadata")
    end

    it "drops an action whose name is kept in an object of its own, however the name is written" do
      pdf = pdf_from(
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [ 3 0 R ] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 200 200 ] /Resources << >> /Annots [ 4 0 R 5 0 R ] >>",
        "<< /Type /Annot /Subtype /Link /Rect [ 0 0 10 10 ] /A << /S 6 0 R /F (tool) >> >>",
        "<< /Type /Annot /Subtype /Link /Rect [ 10 0 20 10 ] /A << /S 7 0 R /F (https://example.com/submit) >> >>",
        "/Launch",
        "/Submit#46orm"
      )

      cleaned = structure_of(described_class.clean(StringIO.new(pdf)).bytes)

      expect(names_in(structure_of(pdf))).to include("/Launch", "/SubmitForm")
      expect(names_in(cleaned) & %w[/Launch /SubmitForm]).to be_empty
    end

    it "drops the script a 3D drawing runs when it opens" do
      pdf = pdf_from(
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [ 3 0 R ] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 200 200 ] /Resources << >> /Annots [ 4 0 R ] >>",
        "<< /Type /Annot /Subtype /3D /Rect [ 0 0 10 10 ] /3DD 5 0 R >>",
        "<< /Type /3D /Subtype /U3D /OnInstantiate 6 0 R /Length 5 >> stream\nhello\nendstream",
        "<< /Length 5 >> stream\nalert\nendstream"
      )

      cleaned = structure_of(described_class.clean(StringIO.new(pdf)).bytes)

      expect(names_in(structure_of(pdf))).to include("/OnInstantiate")
      expect(names_in(cleaned)).not_to include("/OnInstantiate")
    end

    it "drops who wrote a note and when from the note, its popup and its replies, and keeps the words and the look" do
      pdf = pdf_with_annotations(
        "<< /Type /Annot /Subtype /Text /Rect [ 0 0 10 10 ] /Contents (Check this) /C [ 1 0 0 ] /T (A. Reader) /M (D:20270102) /CreationDate (D:20270101) /NM (a-reader-1) /Popup 5 0 R >>",
        "<< /Type /Annot /Subtype /Popup /Rect [ 10 0 90 40 ] /Parent 4 0 R /T (A. Reader) /M (D:20270102) >>",
        "<< /Subtype /Text /Rect [ 0 0 10 10 ] /Contents (Done) /T (B. Writer) /M (D:20270103) /IRT 4 0 R /RT /R >>",
        "<< /Type /Annot /Rect [ 50 50 90 90 ] /Subtype /Highlight /QuadPoints [ 50 90 90 90 50 50 90 50 ] /T (A. Reader) /AAPL:AKExtras << /Copy << /T (A. Reader) >> >> >>"
      )

      note, popup, reply, highlight = cleaned_annotations(pdf)

      expect([ note, popup, reply, highlight ].flat_map(&:keys) & %w[/T /M /CreationDate /NM /AAPL:AKExtras]).to be_empty
      expect(note).to include("/Contents" => "u:Check this", "/C" => [ 1, 0, 0 ], "/Popup" => a_string_ending_with(" R"))
      expect(reply).to include("/Contents" => "u:Done", "/IRT" => a_string_ending_with(" R"), "/RT" => "/R")
      expect(highlight).to include("/QuadPoints" => [ 50, 90, 90, 90, 50, 50, 90, 50 ])
    end

    it "drops the words of a review's state, which name its reviewer and which no page shows" do
      pdf = pdf_with_annotations(
        "<< /Type /Annot /Subtype /Text /Rect [ 0 0 10 10 ] /Contents (Accepted set by A. Reader) /RC (Accepted set by A. Reader) /State (Accepted) /StateModel (Review) >>"
      )

      review = cleaned_annotations(pdf).first

      expect(review.keys & %w[/Contents /RC]).to be_empty
      expect(review).to include("/State" => "u:Accepted")
    end

    it "keeps a form field's name and what is filled in, and drops when it was" do
      pdf = pdf_with_annotations(
        "<< /Type /Annot /Subtype /Widget /FT /Tx /T (city) /V (Springfield) /Rect [ 0 0 90 10 ] /M (D:20270102) /NM (a-reader-1) >>",
        "<< /Type /Annot /Subtype 6 0 R /FT /Tx /T (street) /Rect [ 0 20 90 30 ] /M (D:20270102) >>",
        catalog: "/AcroForm << /Fields [ 4 0 R 5 0 R ] >>", objects: [ "/Widget" ]
      )

      city, street = cleaned_annotations(pdf)

      expect([ city, street ].flat_map(&:keys) & %w[/M /NM]).to be_empty
      expect(city).to include("/T" => "u:city", "/V" => "u:Springfield")
      expect(street).to include("/T" => "u:street")
    end

    it "keeps a font a page happens to call M or T" do
      pdf = pdf_from(
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [ 3 0 R ] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 200 200 ] /Resources << /Font << /M 4 0 R /T 4 0 R >> >> >>",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
      )

      cleaned = structure_of(described_class.clean(StringIO.new(pdf)).bytes)

      expect(names_in(cleaned)).to include("/M", "/T", "/Helvetica")
    end

    it "drops a digital signature with its signer's name, and keeps how it looks" do
      pdf = pdf_with_annotations(
        "<< /Type /Annot /Subtype /Widget /FT /Sig /T (sign) /Rect [ 0 0 90 10 ] /V 5 0 R /AP << /N 6 0 R >> >>",
        catalog: "/AcroForm << /Fields [ 4 0 R ] /SigFlags 3 >>",
        objects: [ "<< /Type /Sig /Filter /Adobe.PPKLite /Name (A. Signer) /M (D:20270102) /ByteRange [ 0 1 2 3 ] /Contents <00> >>",
                   "<< /Type /XObject /Subtype /Form /BBox [ 0 0 90 10 ] /Length 0 >> stream\n\nendstream" ]
      )

      cleaned = structure_of(described_class.clean(StringIO.new(pdf)).bytes)

      expect(cleaned.to_s).not_to include("A. Signer", "D:20270102")
      expect(cleaned.values).to include("value" => include("/Subtype" => "/Widget", "/FT" => "/Sig", "/AP" => { "/N" => a_string_ending_with(" R") }))
    end

    it "drops the signer when the signature's place on the page is an object of its own, and keeps how it looks" do
      pdf = pdf_with_annotations(
        "<< /Type /Annot /Subtype /Widget /Parent 5 0 R /Rect [ 0 0 90 10 ] /AP << /N 7 0 R >> >>",
        catalog: "/AcroForm << /Fields [ 5 0 R 8 0 R ] /SigFlags 3 >> /DSS << /Certs [ 9 0 R ] >>",
        objects: [ "<< /FT /Sig /T (sign) /Kids [ 4 0 R ] /V 6 0 R >>",
                   "<< /Type /Sig /Filter /Adobe.PPKLite /Name (A. Signer) /M (D:20270102) /ByteRange [ 0 1 2 3 ] /Contents <00> >>",
                   "<< /Type /XObject /Subtype /Form /BBox [ 0 0 90 10 ] /Length 12 >> stream\n0 0 9 9 re f\nendstream",
                   "<< /FT /Tx /T (city) /V (Springfield) >>",
                   "<< /Length 9 >> stream\nA. Signer\nendstream" ]
      )

      cleaned = structure_of(described_class.clean(StringIO.new(pdf)).bytes)

      expect(structure_of(pdf).to_s).to include("A. Signer", "D:20270102", "/DSS")
      expect(cleaned.to_s).not_to include("A. Signer", "D:20270102")
      expect(names_in(cleaned)).not_to include("/ByteRange", "/DSS")
      expect(cleaned.values).to include("value" => include("/Subtype" => "/Widget", "/AP" => { "/N" => a_string_ending_with(" R") }))
      expect(cleaned.values).to include("value" => include("/T" => "u:city", "/V" => "u:Springfield"))
    end

    it "keeps how a signature looks when its field is inside a named group, even one that holds itself" do
      pdfs = [ "", "/Parent 5 0 R" ].map do |parent|
        pdf_with_annotations(
          "<< /Type /Annot /Subtype /Widget /FT /Sig /T (sign) /Parent 5 0 R /Rect [ 0 0 90 10 ] /V 6 0 R /AP << /N 7 0 R >> >>",
          catalog: "/AcroForm << /Fields [ 5 0 R ] /SigFlags 3 >>",
          objects: [ "<< /T (group) #{parent} /Kids [ 4 0 R ] >>", "<< /Type /Sig /Name (A. Signer) /ByteRange [ 0 1 2 3 ] /Contents <00> >>",
                     "<< /Type /XObject /Subtype /Form /BBox [ 0 0 90 10 ] /Length 12 >> stream\n0 0 9 9 re f\nendstream" ]
        )
      end

      places = pdfs.map { cleaned_annotations(it).first }

      expect(places).to all(include("/Subtype" => "/Widget", "/FT" => "/Sig", "/AP" => { "/N" => a_string_ending_with(" R") }))
    end

    it "leaves a field that takes its type from its group as it is" do
      pdf = pdf_with_annotations(
        "<< /Type /Annot /Subtype /Widget /Parent 5 0 R /Rect [ 0 0 90 10 ] >>",
        catalog: "/AcroForm << /Fields [ 6 0 R ] >>",
        objects: [ "<< /T (city) /Parent 6 0 R /Kids [ 4 0 R ] >>", "<< /T (address) /FT /Tx /Kids [ 5 0 R ] >>" ]
      )

      expect(cleaned_annotations(pdf).first).not_to include("/FT")
    end

    it "drops what a design program keeps about its own file, and when a page last changed" do
      pdf = pdf_from(
        "<< /Type /Catalog /Pages 2 0 R /PieceInfo << /Draw << /LastModified (D:20270102) /Private (A. Writer) >> >> >>",
        "<< /Type /Pages /Kids [ 3 0 R ] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 200 200 ] /Resources << >> /LastModified (D:20270102) /PieceInfo 4 0 R >>",
        "<< /Draw << /LastModified (D:20270102) /Private (A. Writer) >> >>"
      )

      cleaned = structure_of(described_class.clean(StringIO.new(pdf)).bytes)

      expect(names_in(structure_of(pdf))).to include("/PieceInfo", "/LastModified")
      expect(names_in(cleaned) & %w[/PieceInfo /LastModified]).to be_empty
      expect(cleaned.to_s).not_to include("A. Writer", "D:20270102")
    end

    it "cleans a PDF of many dropped actions and many references in seconds" do
      dropped = 20_000
      pdf = pdf_from(
        "<< /Type /Catalog /Pages 2 0 R /Gone [ #{(5...5 + dropped).map { "#{it} 0 R" }.join(" ")} ] /Kept 4 0 R >>",
        "<< /Type /Pages /Kids [ 3 0 R ] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 200 200 ] /Resources << >> >>",
        "[ #{"3 0 R " * 200_000} ]",
        *Array.new(dropped, "<< /S /Launch >>")
      )

      expect { Timeout.timeout(8) { described_class.clean(StringIO.new(pdf)) } }.not_to raise_error
    end

    it "refuses a PDF whose structure would be larger than the limit" do
      pdf = plain_pdf
      stub_const("#{described_class}::FILE_SIZE", 100)

      expect(refusal_of(pdf)).to eq(:not_cleaned)
    end

    it "gives qpdf nothing from the app's environment but the path" do
      pdf = plain_pdf
      environments = []
      allow(Open3).to receive(:popen3).and_wrap_original do |original, *arguments, **options, &block|
        environments << [ arguments.first, options[:unsetenv_others] ]
        original.call(*arguments, **options, &block)
      end

      described_class.clean(StringIO.new(pdf))

      expect(environments.uniq).to eq([ [ { "PATH" => ENV["PATH"] }, true ] ])
    end

    it "keeps a link to a web address" do
      cleaned = structure_of(described_class.clean(StringIO.new(booby_trapped_pdf)).bytes)

      expect(cleaned.values).to include("value" => include("/Subtype" => "/Link", "/A" => { "/S" => "/URI", "/URI" => "u:https://example.com/" }))
    end

    it "keeps every null and false inside the arrays it walks" do
      pdf = pdf_from(
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [ 3 0 R ] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 200 200 ] /Resources << >> /Annots [ 4 0 R ] /Extend [ true false ] >>",
        "<< /Type /Annot /Subtype /Link /Rect [ 0 0 10 10 ] /Dest [ 3 0 R /XYZ null null null ] >>"
      )

      cleaned = structure_of(described_class.clean(StringIO.new(pdf)).bytes)

      expect(cleaned.values).to include("value" => include("/Dest" => [ a_string_matching(/\A\d+ 0 R\z/), "/XYZ", nil, nil, nil ]))
      expect(cleaned.values).to include("value" => include("/Extend" => [ true, false ]))
    end

    it "hands qpdf only files named .pdf or .json, the only ones Ubuntu's AppArmor profile lets it open" do
      pdf = plain_pdf
      paths = []
      allow(Open3).to receive(:popen3).and_wrap_original do |original, *arguments, &block|
        paths.concat(arguments.grep(%r{\A/}))
        original.call(*arguments, &block)
      end

      described_class.clean(StringIO.new(pdf))

      expect(paths).not_to be_empty
      expect(paths).to all(match(/\.(pdf|json)\z/))
    end

    it "refuses with not cleaned when qpdf is not installed" do
      pdf = plain_pdf
      allow(Open3).to receive(:popen3).and_raise(Errno::ENOENT)

      expect(refusal_of(pdf)).to eq(:not_cleaned)
    end

    it "reports the error behind a not cleaned refusal, so a host missing qpdf is seen" do
      pdf = plain_pdf
      allow(Open3).to receive(:popen3).and_raise(Errno::ENOENT)
      allow(Rails.error).to receive(:report)

      refusal_of(pdf)

      expect(Rails.error).to have_received(:report).with(an_instance_of(Errno::ENOENT), handled: true)
    end

    it "refuses with not cleaned a file that starts like a PDF but qpdf cannot read" do
      expect(refusal_of("%PDF-1.7\nnothing a reader could use")).to eq(:not_cleaned)
    end
  end
end
