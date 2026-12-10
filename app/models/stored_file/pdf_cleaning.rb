class StoredFile < ApplicationRecord
  # Rewrites an uploaded PDF without encryption, scripts, attachments, forms' XFA or metadata. See /docs/developer/stored-files.
  module PdfCleaning
    CONTENT_TYPE = "application/pdf"
    QPDF = "qpdf"
    DEADLINE = 30
    # qpdf exits 3 when it succeeded with warnings, which a repaired cross-reference table gives.
    SUCCEEDED = [ 0, 3 ].freeze
    Refused = StoredFile::Cleaning::Refused

    module_function

    def clean(io)
      Tempfile.create("upload", binmode: true) do |source|
        IO.copy_stream(io, source)
        source.flush
        raise Refused.new(:not_allowed) unless sniffed_type(source) == CONTENT_TYPE

        Tempfile.create([ "cleaned", ".pdf" ], binmode: true) do |cleaned|
          rewrite(source.path, cleaned.path)
          StoredFile::Cleaning::Cleaned.new(bytes: File.binread(cleaned.path), content_type: CONTENT_TYPE, extension: "pdf", width: nil, height: nil)
        end
      end
    end

    def rewrite(source, destination)
      qpdf!("--decrypt", "--remove-restrictions", "--object-streams=generate", "--linearize", source, destination)
    end

    def qpdf!(*arguments)
      run_qpdf(*arguments) or raise Refused.new(:not_cleaned)
    end

    # Killed at the deadline and its output discarded, as Details runs exiftool; stderr is read and dropped.
    def run_qpdf(*arguments)
      Open3.popen3(QPDF, *arguments) do |stdin, stdout, stderr, waiter|
        stdin.close
        readers = [ stdout, stderr ].map { |stream| Thread.new { stream.read } }
        finished = waiter.join(DEADLINE)
        Process.kill("KILL", waiter.pid) unless finished
        waiter.join
        output, = readers.map(&:value)
        output if finished && SUCCEEDED.include?(waiter.value.exitstatus)
      end
    end

    # What the bytes are, whatever they were named, as the image cleaner sniffs them.
    def sniffed_type(source)
      source.rewind
      Marcel::MimeType.for(source)
    end

    private_class_method :rewrite, :qpdf!, :run_qpdf, :sniffed_type
  end
end
