# frozen_string_literal: true

# qpdf run on a PDF's bytes, for the specs that build PDFs and read back what cleaning made of them.
module QpdfHelpers
  def qpdf(*arguments, input)
    Tempfile.create([ "input", ".pdf" ], binmode: true) do |file|
      file.write(input)
      file.flush
      output, errors, status = Open3.capture3("qpdf", *arguments, file.path, "-", binmode: true)
      raise "qpdf exited #{status.exitstatus}: #{errors}" unless [ 0, 3 ].include?(status.exitstatus)

      output
    end
  end

  def qpdf_status(*arguments, input)
    Tempfile.create([ "input", ".pdf" ], binmode: true) do |file|
      file.write(input)
      file.flush
      Open3.capture2("qpdf", *arguments, file.path, binmode: true, err: File::NULL).last.exitstatus
    end
  end
end
