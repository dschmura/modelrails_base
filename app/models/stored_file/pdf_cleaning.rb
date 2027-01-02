class StoredFile < ApplicationRecord
  # Rewrites an uploaded PDF without encryption, scripts, attachments, forms' XFA, metadata or the names of who wrote its notes. See /docs/developer/stored-files.
  module PdfCleaning
    CONTENT_TYPE = "application/pdf"
    QPDF = "qpdf"
    DEADLINE = 30
    # The same as the cell's, in hotcell/operations/stored_files.rb: a small PDF can hold a structure of gigabytes.
    FILE_SIZE = 64 * 1024**2
    # qpdf exits 3 when it succeeded with warnings, which a repaired cross-reference table gives.
    SUCCEEDED = [ 0, 3 ].freeze
    Refused = StoredFile::Cleaning::Refused
    DROPPED_KEYS = %w[/AA /OpenAction /OnInstantiate /JavaScript /JS /EmbeddedFiles /EF /XFA /Metadata /PieceInfo /LastModified].freeze
    DROPPED_ACTIONS = %w[/JavaScript /Launch /SubmitForm /ImportData].freeze
    # When a note was written, its own id, and the copy of it Apple's Markup keeps for editing it again.
    NOTE_DETAILS = %w[/M /CreationDate /NM /AAPL:AKExtras].freeze
    # How many groups up a field's type is looked for, since a group can name itself as its own parent.
    FIELD_DEPTH = 32
    DROPPED_TRAILER_KEYS = %w[/Info /Encrypt].freeze
    DECRYPT = %w[--decrypt --remove-restrictions].freeze
    STRUCTURE = %w[--json-output=2 --json-stream-data=none].freeze
    REWRITE = %w[--object-streams=generate --linearize].freeze
    # A sentinel told apart by identity, so nothing a PDF holds can equal it.
    CUT = Object.new.freeze

    module_function

    def clean(io)
      Tempfile.create([ "upload", ".pdf" ], binmode: true) do |source|
        IO.copy_stream(io, source)
        source.flush
        raise Refused.new(:not_allowed) unless sniffed_type(source) == CONTENT_TYPE

        StoredFile::Cleaning::Cleaned.new(bytes: rewritten(source.path), content_type: CONTENT_TYPE, extension: "pdf", width: nil, height: nil)
      end
    rescue Refused, ::HotCell::TransientFailure
      raise
    # A hostile structure breaks the JSON walk in ways no list names, so any error refuses the file now, never leaving it stuck.
    rescue StandardError => error
      Rails.logger.warn("StoredFile PDF was not cleaned: #{error.class}")
      Rails.error.report(error, handled: true)
      raise Refused.new(:not_cleaned)
    end

    # qpdf has no option that drops scripts or attachments, so they are cut from its JSON and the file rewritten from that.
    def rewritten(source)
      Dir.mktmpdir("pdf") do |directory|
        decrypted, structure, scrubbed_json, cleaned, checked = %w[decrypted.pdf structure.json scrubbed.json cleaned.pdf checked.json].map { File.join(directory, it) }
        step("open", [ source ], [ decrypted, structure ])
        json = JSON.parse(File.read(structure))
        blank_photos(decrypted, json)
        File.write(scrubbed_json, JSON.generate(scrubbed(json)))
        step("rewrite", [ decrypted, scrubbed_json ], [ cleaned, checked ])
        checked_json, bytes = JSON.parse(File.read(checked)), File.binread(cleaned)
        raise Refused.new(:not_cleaned) unless cleaned?(checked_json) && PdfPhotos.blank?(bytes, checked_json.fetch("qpdf").last, size_before: File.size(decrypted))

        bytes
      end
    end

    def blank_photos(decrypted, json)
      bytes = File.binread(decrypted)
      PdfPhotos.blank!(bytes, json.fetch("qpdf").last)
      File.binwrite(decrypted, bytes)
    end

    # In the Hot Cell when it is on, here otherwise; the cell runs the same two steps with the same arguments.
    def step(name, inputs, outputs)
      return step_in_cell(name, inputs, outputs) if StoredFiles::HotCell::Pdf::Qpdf.enabled?

      name == "open" ? decrypt(*inputs, *outputs) : rewrite(*inputs, *outputs)
    end

    def step_in_cell(name, inputs, outputs)
      files = inputs.map { File.open(it, "rb") } + outputs.map { File.open(it, "wb") }
      StoredFiles::HotCell::Pdf::Qpdf.perform_in_hotcell(files.first(inputs.size), files.last(outputs.size), { step: name })
    rescue ::HotCell::PermanentFailure => error
      raise Refused.new(:locked) if error.try(:hot_cell_failure)&.cause == ::HotCell::Codes::PROTECTED

      raise
    ensure
      files&.each(&:close)
    end

    def decrypt(source, decrypted, structure)
      raise Refused.new(:locked) if locked?(source)

      qpdf!(*DECRYPT, source, decrypted)
      qpdf!(*STRUCTURE, decrypted, structure)
    end

    def rewrite(decrypted, scrubbed_json, cleaned, checked)
      qpdf!(decrypted, "--update-from-json=#{scrubbed_json}", *REWRITE, cleaned)
      qpdf!(*STRUCTURE, cleaned, checked)
    end

    # qpdf exits 0 from --requires-password only when a password it was not given is needed to open the file.
    def locked?(source)
      _, status = run_qpdf("--requires-password", source)
      status&.zero?
    end

    # Objects that are a dropped action or attachment lose every reference to them, so qpdf leaves them out when it writes.
    def scrubbed(json)
      objects = json.fetch("qpdf").last
      gone = objects.filter_map { |key, object| key.delete_prefix("obj:") if dropped?(object["value"], objects) }.to_set
      objects.each_value do |object|
        object["value"] = without(object["value"], gone, objects).then { it.equal?(CUT) ? nil : it } if object.key?("value")
        object["stream"]["dict"] = without(object["stream"]["dict"], gone, objects) if object.key?("stream")
      end
      objects.fetch("trailer").fetch("value").except!(*DROPPED_TRAILER_KEYS)
      json
    end

    # Only what was cut is left out; a null or false in the PDF is a value and stays.
    def without(value, gone, objects)
      case value
      when Hash
        return CUT if dropped?(value, objects)

        kept = value.except(*DROPPED_KEYS, *details_in(value, objects))
        kept["/FT"] = "/Sig" if signature_place?(value, objects)
        kept.transform_values { without(it, gone, objects) }.reject { |_, inner| inner.equal?(CUT) }
      when Array then value.map { without(it, gone, objects) }.reject { it.equal?(CUT) }
      when String then gone.include?(value) || dropped?(value, objects) ? CUT : value
      else value
      end
    end

    # An action's name can be an object of its own, which its action only refers to.
    def dropped?(value, objects)
      DROPPED_ACTIONS.include?(value) ||
        (value.is_a?(Hash) && (DROPPED_ACTIONS.include?(value["/S"]) || value["/Subtype"] == "/FileAttachment" || signature?(value, objects)))
    end

    # It names its signer and no longer verifies, since the file has changed. How it looks is on its form field.
    def signature?(value, objects) = value.key?("/ByteRange") || resolved(value["/Type"], objects) == "/Sig"

    # qpdf takes the type off a signature's field as it drops the signature, and Apple's readers draw no field without one.
    def signature_place?(value, objects)
      return false unless resolved(value["/Subtype"], objects) == "/Widget"

      field = value
      FIELD_DEPTH.times do
        return false if field.key?("/FT")

        field = resolved(field["/Parent"], objects)
        break unless field.is_a?(Hash)
      end
      true
    end

    # The catalog's /DSS holds the certificates of everyone who signed.
    def details_in(value, objects) = value.key?("/Pages") ? [ "/DSS" ] : note_details(value, objects)

    # The keys of an annotation that say who wrote it or when. On a form field, /T is the field's name and not a person's.
    def note_details(value, objects)
      return [] unless value.key?("/Rect") || resolved(value["/Type"], objects) == "/Annot"

      keys = NOTE_DETAILS.dup
      keys << "/T" unless resolved(value["/Subtype"], objects) == "/Widget"
      # A review's state repeats its reviewer's name in words no page shows: "Accepted set by ...".
      keys.push("/Contents", "/RC") if value.key?("/State")
      keys
    end

    def resolved(value, objects) = value.is_a?(String) && objects.key?("obj:#{value}") ? objects.dig("obj:#{value}", "value") : value

    # The rewritten file, read back: nothing it should have dropped may be left anywhere in it.
    def cleaned?(json)
      objects = json.fetch("qpdf").last
      trailer = objects.dig("trailer", "value")
      trailer.is_a?(Hash) && !trailer.keys.intersect?(DROPPED_TRAILER_KEYS) &&
        objects.values.none? { |object| dangerous?(object["value"], objects) || dangerous?(object.dig("stream", "dict"), objects) }
    end

    def dangerous?(value, objects)
      case value
      when Hash then dropped?(value, objects) || value.keys.intersect?(DROPPED_KEYS + details_in(value, objects)) || value.values.any? { dangerous?(it, objects) }
      when Array then value.any? { dangerous?(it, objects) }
      else dropped?(value, objects)
      end
    end

    def qpdf!(*arguments)
      output, status = run_qpdf(*arguments)
      raise Refused.new(:not_cleaned) unless SUCCEEDED.include?(status)

      output
    end

    # Killed at the deadline and its output discarded, as Details runs exiftool; stderr is read and dropped.
    def run_qpdf(*arguments)
      Open3.popen3(ENV.slice("PATH"), QPDF, *arguments, unsetenv_others: true, rlimit_fsize: FILE_SIZE) do |stdin, stdout, stderr, waiter|
        stdin.close
        readers = [ stdout, stderr ].map { |stream| Thread.new { stream.read } }
        finished = waiter.join(DEADLINE)
        Process.kill("KILL", waiter.pid) unless finished
        waiter.join
        output, = readers.map(&:value)
        [ output, waiter.value.exitstatus ] if finished
      end
    end

    # What the bytes are, whatever they were named, as the image cleaner sniffs them.
    def sniffed_type(source)
      source.rewind
      Marcel::MimeType.for(source)
    end

    private_class_method :rewritten, :blank_photos, :step, :step_in_cell, :decrypt, :rewrite, :locked?, :scrubbed, :without, :dropped?, :signature?, :signature_place?, :details_in, :note_details, :resolved, :cleaned?, :dangerous?, :qpdf!, :run_qpdf, :sniffed_type
  end
end
