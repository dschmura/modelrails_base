# For a picture other people see: it is cleaned as it is assigned, whoever assigns it, or refused and never kept raw.
# See /docs/developer/avatars-and-logos (Storage).
module CleansPictures
  extend ActiveSupport::Concern

  LARGEST = 5.megabytes

  included do
    validate { picture_refusals.each { |name, (reason, options)| errors.add(name, reason, **options) } }
  end

  def reload(...) = super.tap { @picture_refusals = nil }

  private

  # A refusal lasts until the picture is assigned again or the record is reloaded, as an assignment itself does.
  def picture_refusals = @picture_refusals || {}

  # Yields what to attach: a PNG's own pixels, as the cropper sends, or else a cleaned copy.
  def assign_clean_picture(name, attachable)
    @picture_refusals = picture_refusals.except(name)
    return yield(attachable) if attachable.nil? || attachable == ""

    picture = clean_picture(name, attachable)
    picture ? yield(picture) : attachment_changes.delete(name.to_s)
  end

  def clean_picture(name, attachable)
    io = picture_io(attachable)
    return refuse_picture(name, :invalid) unless io
    return refuse_picture(name, :less_than, count: ActiveSupport::NumberHelper.number_to_human_size(LARGEST)) if io.size >= LARGEST

    drawn = StoredFile::Cleaning.drawn_png(io)
    return { io: StringIO.new(drawn), filename: "#{name}.png", content_type: "image/png" } if drawn

    cleaned = StoredFile::Cleaning.clean_image(io)
    { io: StringIO.new(cleaned.bytes), filename: "#{name}.#{cleaned.extension}", content_type: cleaned.content_type }
  rescue StoredFile::Cleaning::Refused => refusal
    refuse_picture(name, refusal.reason == :not_allowed ? :invalid : :not_cleaned)
  rescue HotCell::TransientFailure
    refuse_picture(name, :not_cleaned)
  end

  def refuse_picture(name, reason, **options)
    @picture_refusals = picture_refusals.merge(name => [ reason, options ])
    nil
  end

  # Every form Active Storage attaches; nil for anything else, and for a signed id that names no blob.
  def picture_io(attachable)
    case attachable
    when Hash then attachable.with_indifferent_access[:io].then { it.try(:tempfile) || it }
    when String then picture_io(ActiveStorage::Blob.find_signed(attachable))
    when ActiveStorage::Blob then StringIO.new(attachable.download_chunk(0...LARGEST))
    when Pathname then attachable.open("rb")
    when File, Tempfile then attachable
    else attachable.try(:tempfile)
    end
  end
end
