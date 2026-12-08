# frozen_string_literal: true

# Which tags to read comes from the app; exiftool runs here, and only its JSON comes back.
class StoredFilesDetailsExiftool < ::HotCell::Operation
  operation "stored_files.details.exiftool"

  limits deadline: 10, memory: 1024 * 1024**2, file_size: 1024**2, open_files: 64

  TAG = /\A[A-Za-z][A-Za-z0-9-]{0,63}\z/

  def perform(inputs, _outputs, tags:)
    source, = inputs
    raise ::HotCell::UnreadableInput, "tags must be a list of tag names" unless tags.is_a?(Array) && tags.all? { |tag| tag.is_a?(String) && tag.match?(TAG) }

    result = run_tool("exiftool", "-j", "-n", "-G1", *tags.map { |tag| "-#{tag}" }, source.fd_path, pass: [ source.to_io ])
    raise ::HotCell::UnreadableInput, "exiftool exited #{result.status.exitstatus}" unless result.ok?

    JSON.parse(result.out).first.except("SourceFile")
  rescue JSON::ParserError
    raise ::HotCell::UnreadableInput, "exiftool said something that is not JSON"
  end
end
