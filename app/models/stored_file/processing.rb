class StoredFile < ApplicationRecord
  # A stored file's way from upload to ready. See /docs/developer/stored-files.
  module Processing
    extend ActiveSupport::Concern

    class NotWaiting < StandardError; end

    STUCK_AFTER = 30.minutes

    included do
      scope :stuck, -> { where(state: "processing", updated_at: ...STUCK_AFTER.ago) }
    end

    # The revision the job is enqueued with: it writes nothing once an edit has moved it on.
    def begin_processing!
      moved = StoredFile.where(id:, state: "waiting").update_all(state: "processing", updated_at: Time.current)
      raise NotWaiting, "stored file #{id} is not waiting" if moved.zero?

      reload.revision
    end

    def bump_revision! = increment!(:revision, touch: true)

    # The lowest of the kind's ceiling in config/stored_files.yml and the holder's own limit.
    def limit_for(key)
      [ StoredFiles.config[kind.to_sym][key], holder&.stored_file_limits&.dig(kind.to_sym, key) ].compact.min
    end

    def process(revision)
      Tempfile.create("stored_file", binmode: true) do |source|
        upload.download { |chunk| source.write(chunk) }
        cleaned = Cleaning.clean_image(rewound(source), filename: "upload")
        found = Details.extract(rewound(source), filename: details&.dig("filename"))
        attach_made(cleaned, rewound(source).read)
        update!(state: "ready", details: details.to_h.merge(found), width: cleaned.width, height: cleaned.height,
                original_content_type: Marcel::MimeType.for(rewound(source)), original_key_fingerprint: Original.fingerprint(Original.key))
      end
      upload.purge
    end

    private

    def rewound(source)
      source.flush
      source.tap(&:rewind)
    end

    # Under neutral names, and the cleaned copy's size is known, so nothing analyzes it again.
    def attach_made(cleaned, raw)
      self.original = { io: StringIO.new(Original.encrypt(raw, stored_file_id: id)), **Original::STORED_AS }
      self.file = { io: StringIO.new(cleaned.bytes), filename: "file.#{cleaned.extension}", content_type: cleaned.content_type, identify: false,
                    metadata: { analyzed: true, width: cleaned.width, height: cleaned.height } }
      save!
    end
  end
end
