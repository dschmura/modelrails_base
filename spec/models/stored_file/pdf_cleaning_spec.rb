require "rails_helper"

RSpec.describe StoredFile::PdfCleaning do
  def pdf_from(*objects, trailer: "")
    body = objects.each_with_index.map { |object, index| "#{index + 1} 0 obj #{object} endobj\n" }.join
    source = "%PDF-1.7\n#{body}trailer << /Size #{objects.size + 1} /Root 1 0 R #{trailer} >>\n%%EOF\n"
    qpdf("-", "-", stdin: source)
  end

  def plain_pdf
    pdf_from(
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [ 3 0 R ] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 200 200 ] /Resources << >> >>"
    )
  end

  def encrypted(bytes, user:)
    qpdf("--encrypt", user, "owner", "256", "--print=none", "--modify=none", "--", "-", "-", stdin: bytes)
  end

  def qpdf(*arguments, stdin:)
    output, status = Open3.capture2("qpdf", *arguments, stdin_data: stdin, binmode: true, err: File::NULL)
    raise "qpdf exited #{status.exitstatus}" unless [ 0, 3 ].include?(status.exitstatus)

    output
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
  end
end
