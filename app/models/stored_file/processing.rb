class StoredFile < ApplicationRecord
  # A stored file's way from upload to ready. See /docs/developer/stored-files.
  module Processing
    extend ActiveSupport::Concern

    class NotWaiting < StandardError; end
    # A drawing stopped at its deadline, raised so the job tries once more; the file stays processing.
    class SlowDrawing < StandardError; end

    STUCK_AFTER = 30.minutes
    # The srcset widths, made once by the job: the route serves only these and never transforms on request.
    SIZES = [ 320, 640, 1280, 2048 ].freeze
    # Known by its bytes, never its declared type; an image whose bytes are an SVG is drawn to a PNG.
    SVG_CONTENT_TYPE = "image/svg+xml"

    included do
      # An attempt is stuck 30 minutes after it started; a job that never started, only after sweep_after, so a backlog only delays.
      scope :stuck, -> {
        processing = where(state: "processing")
        processing.where(processing_started_at: ...STUCK_AFTER.ago)
                  .or(processing.where(processing_started_at: nil, updated_at: ...StoredFiles.config.sweep_after.ago))
      }
    end

    # The revision the job is enqueued with: it writes nothing once an edit has moved it on.
    def begin_processing!
      moved = StoredFile.where(id:, state: "waiting").update_all(state: "processing", updated_at: Time.current)
      raise NotWaiting, "stored file #{id} is not waiting" if moved.zero?

      reload.revision
    end

    def bump_revision! = increment!(:revision, touch: true)

    # The raw upload and the type its bytes are, for an image still waiting or processing; else nil.
    def preview_upload
      return unless kind == "image" && upload.attached? && upload.content_type != "application/pdf" && state.in?(%w[waiting processing])

      bytes = upload.download
      type = Marcel::MimeType.for(StringIO.new(bytes))
      [ bytes, type ] if ApplicationRecord::IMAGE_CONTENT_TYPES.include?(type)
    rescue ActiveStorage::FileNotFoundError
      nil
    end

    # The lowest of the workspace's own limit (the app's, for a logo, avatar or file in no workspace) and the holder's; 0 for a file type turned off.
    def limit_for(key)
      [ workspace_limit(kind, key) || 0, holder&.stored_file_limits&.dig(kind.to_sym, key) ].compact.min
    end

    def sized(width)
      raise ArgumentError, "#{width} is not one of #{SIZES}" unless SIZES.include?(width)

      file.variant(sized_to(width))
    end

    # The cleaned file cut to `edits["crop"]`, in the file's own pixels, or to a centred square when that crop does not fit.
    def public_variant
      cropping = cropped(file.blob) if file.attached?
      file.variant(cropping) if cropping
    end

    # For the sweep: the same guarded refusal, so a job that finishes first wins.
    def fail_stuck!(revision) = refuse(revision, "stuck")

    # For the job, once its retries of a transient cell failure run out.
    def fail_unavailable!(revision) = refuse(revision, "cleaner_unavailable")

    # For the job, once its second drawing stops at the deadline too.
    def fail_slow!(revision) = refuse(revision, "too_large")

    # Takes the row before opening any bytes, stamping when this attempt started.
    def process(revision)
      return unless started?(revision)
      return refuse(revision, "no_upload") unless upload.attached?
      return refuse(revision, "file_type_turned_off") unless workspace_limit(kind, :size)

      Tempfile.create("stored_file", binmode: true) do |source|
        return refuse(revision, "too_large") unless copied_within(limit_for(:size), source)

        original_content_type = Marcel::MimeType.for(rewound(source))
        svg = kind == "image" && original_content_type == SVG_CONTENT_TYPE
        return refuse(revision, "file_type_turned_off") if svg && !workspace_limit(:svg, :size)
        return refuse(revision, "too_large") if svg && source.size > workspace_limit(:svg, :size)

        cleaned = cleaned_from(rewound(source), svg:)
        # A rewrite can grow a file, so the cleaned copy is held to the same limit before anything is stored.
        return refuse(revision, "too_large") if cleaned.bytes.bytesize > limit_for(:size)

        found = details_from(rewound(source), svg:)
        made = made_blobs(cleaned, rewound(source).read)
        return purge_made(made) unless committed?(revision, made, state: "ready", details: details.to_h.merge(found), width: cleaned.width, height: cleaned.height,
                                                  original_content_type:, original_key_fingerprint: Original.fingerprint(Original.key))
      end
      upload.purge
      refresh_holder
    rescue Cleaning::Refused => refusal
      return refuse(revision, refusal.reason.to_s) unless refusal.deadline?

      between_attempts(revision)
      raise SlowDrawing, "drawing stopped at its deadline"
    rescue HotCell::TransientFailure
      between_attempts(revision)
      raise
    end

    private

    def cleaned_from(source, svg:)
      return PdfCleaning.clean(source) if kind == "pdf"
      return SvgDrawing.draw(source) if svg

      Cleaning.clean_image(source, filename: "upload", pixels: workspace_limit(:image, :pixels), longest_side: workspace_limit(:image, :longest_side))
    end

    # The workspace's own value (false when its admin turned the file type off) for files its rich text holds; logos and avatars keep the app's.
    def workspace_limit(file_type, key)
      return workspace.file_limit(file_type, key) if workspace && (holder.nil? || holder.is_a?(WritesRichTextFiles))

      StoredFiles.config[file_type.to_sym][key]
    end

    # A PDF's image tags mean something else (its Creator wrote it); an SVG's XML is never handed to exiftool.
    def details_from(source, svg:)
      return {} if kind == "pdf"
      return { "alt" => Details.text(SvgDrawing.suggested_alt(source)) }.compact if svg

      Details.extract(source, filename: details&.dig("filename"))
    end

    # Stamps when this attempt started and sets nothing else, so updated_at keeps the claim's time.
    def started?(revision) = StoredFile.where(id:, state: "processing", revision:).update_all(processing_started_at: Time.current) == 1

    # An attempt ending in a retry clears its stamp, so a retry waiting in the queue reads as not started.
    def between_attempts(revision) = StoredFile.where(id:, state: "processing", revision:).update_all(processing_started_at: nil)

    # Writes only while the row is still processing at this revision: a later edit always wins.
    def concluded?(revision, **changes)
      StoredFile.where(id:, state: "processing", revision:).update_all(**changes, updated_at: Time.current) == 1
    end

    # Attaches this run's blobs only in the transaction that wins the row, so a losing run never touches the winner's.
    def committed?(revision, made, **changes)
      StoredFile.transaction do
        next false unless concluded?(revision, **changes)

        reload
        file.attach!(made.fetch(:file))
        original.attach!(made.fetch(:original))
        true
      end
    end

    def refuse(revision, reason)
      concluded?(revision, state: "failed", failure: reason).tap do |won|
        next unless won

        upload.purge
        refresh_holder
      end
    end

    # The holder's readers redraw the figure; a refresh carries no content, and its failure never undoes the conclusion.
    def refresh_holder
      broadcast_refresh_to(holder) if holder
    rescue StandardError => error
      Rails.logger.error("Broadcast failed for StoredFile##{id}: #{error.class}: #{error.message}")
    end

    def crop_within(width, height)
      crop = edits.to_h["crop"]
      x, y, w, h = crop.values_at("x", "y", "w", "h").map { |value| Integer(value, exception: false) } if crop.is_a?(Hash)
      return [ x, y, w, h ] if [ x, y, w, h ].all?(Integer) && x >= 0 && y >= 0 && w.positive? && h.positive? && x + w <= width && y + h <= height

      side = [ width, height ].min
      [ (width - side) / 2, (height - side) / 2, side, side ]
    end

    # Never attached, so purging them leaves every attachment as it was.
    def purge_made(made)
      made.each_value do |blob|
        blob.variant_records.each { |record| record.image.purge }
        blob.purge
      end
    end

    # Counts the bytes storage holds, not the size the browser declared, and stops at the limit.
    def copied_within(limit, source)
      copied = 0
      upload.download do |chunk|
        copied += chunk.bytesize
        return false if copied > limit

        source.write(chunk)
      end
      true
    end

    def rewound(source)
      source.flush
      source.tap(&:rewind)
    end

    # Under neutral names, and the cleaned copy's size is known, so nothing analyzes it again.
    def made_blobs(cleaned, raw)
      original = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(Original.encrypt(raw, stored_file_id: id)), **Original::STORED_AS)
      file = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(cleaned.bytes), filename: "file.#{cleaned.extension}", content_type: cleaned.content_type,
                                                    identify: false, metadata: { analyzed: true, width: cleaned.width, height: cleaned.height }.compact)
      if kind == "image"
        SIZES.each { |width| file.variant(sized_to(width)).processed }
        cropped(file)&.then { |cropping| file.variant(cropping).processed }
      end
      { file:, original: }
    end

    def sized_to(width) = { resize_to_limit: [ width, width ], saver: { strip: true } }

    def cropped(blob)
      width, height = blob.metadata.values_at(:width, :height)
      return unless holder&.stored_file_cropped?(self) && width.is_a?(Integer) && height.is_a?(Integer)

      { crop: crop_within(width, height), saver: { strip: true } }
    end
  end
end
