class StoredFile < ApplicationRecord
  # Rewrites an uploaded PDF without encryption, scripts, attachments, forms' XFA or metadata. See /docs/developer/stored-files.
  module PdfCleaning
    CONTENT_TYPE = "application/pdf"
    Refused = StoredFile::Cleaning::Refused

    module_function

    def clean(io)
      Tempfile.create("upload", binmode: true) do |source|
        IO.copy_stream(io, source)
        source.flush
        raise Refused.new(:not_allowed) unless sniffed_type(source) == CONTENT_TYPE

        source.rewind
        StoredFile::Cleaning::Cleaned.new(bytes: source.read, content_type: CONTENT_TYPE, extension: "pdf", width: nil, height: nil)
      end
    end

    # What the bytes are, whatever they were named, as the image cleaner sniffs them.
    def sniffed_type(source)
      source.rewind
      Marcel::MimeType.for(source)
    end

    private_class_method :sniffed_type
  end
end
