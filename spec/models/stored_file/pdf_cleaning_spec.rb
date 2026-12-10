require "rails_helper"

RSpec.describe StoredFile::PdfCleaning do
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

  def encrypted(bytes, user:)
    qpdf("--encrypt", user, "owner", "256", "--print=none", "--modify=none", "--", bytes)
  end

  def encrypted?(bytes)
    qpdf_status("--is-encrypted", bytes).zero?
  end

  def qpdf(*arguments, input)
    Tempfile.create("input", binmode: true) do |file|
      file.write(input)
      file.flush
      output, status = Open3.capture2("qpdf", *arguments, file.path, "-", binmode: true, err: File::NULL)
      raise "qpdf exited #{status.exitstatus}" unless [ 0, 3 ].include?(status.exitstatus)

      output
    end
  end

  def qpdf_status(*arguments, input)
    Tempfile.create("input", binmode: true) do |file|
      file.write(input)
      file.flush
      Open3.capture2("qpdf", *arguments, file.path, binmode: true, err: File::NULL).last.exitstatus
    end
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
  end
end
