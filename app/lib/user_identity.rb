class UserIdentity < Identity
  def image = model.avatar
  def image_original = model.avatar_original
  def source = model.avatar_source
  def available_sources = model.available_avatar_sources

  # Nil unless "gravatar" is an actually-available source: has_gravatar is
  # written asynchronously (CheckGravatarJob), and this surface must never
  # contradict available_sources during that window.
  def gravatar_url(size: 256)
    return nil unless available_sources.include?("gravatar")
    model.gravatar_url(size: size)
  end

  # A ready stored original through the files route; until then the attachment Identity falls back to. See /docs/developer/stored-files.
  def cropper_url(&attachment_url)
    file = ready_original_file
    file ? Rails.application.routes.url_helpers.stored_file_path(file.signed_id(purpose: :stored_file)) : super
  end

  private

  def assign_image(file) = model.avatar = file
  def assign_image_original(file) = @incoming_original = file
  def write_source(value) = model.avatar_source = value

  def original_file = model.stored_files.order(:id).last

  def ready_original_file = original_file&.then { |file| file if file.state == "ready" }

  def apply_crop_metadata(raw)
    coords = safe_parse_coordinates(raw)
    return @incoming_crop = coords if @incoming_original
    return super unless coords && (file = original_file)

    file.update!(edits: file.edits.to_h.merge("crop" => coords))
  end

  # The original and the user's save land together, or neither does.
  def save_result
    return super unless @incoming_original

    stored_file = StoredFile.new(holder: model, uploader: model, kind: "image", state: "processing", edits: @incoming_crop ? { "crop" => @incoming_crop } : {})
    refusal = refused_original(stored_file)
    return refusal if refusal

    blob = uploaded_blob
    result = nil
    model.transaction do
      result = store_original(stored_file, blob)
      result = super if result.success?
      raise ActiveRecord::Rollback unless result.success?
    end
    result.success? ? image_original.purge : blob.purge
    result
  end

  # Refused before any blob is written: a param that is not an uploaded file, or one past the limit the job would refuse it at.
  def refused_original(stored_file)
    return refused(:invalid) unless %i[read content_type size].all? { |reader| @incoming_original.respond_to?(reader) }

    limit = stored_file.limit_for(:size)
    refused(:less_than_or_equal_to, count: ActiveSupport::NumberHelper.number_to_human_size(limit)) if @incoming_original.size > limit
  end

  def refused(type, **options)
    Result.new(success: false, error: :invalid, error_message: ActiveModel::Error.new(model, :avatar_original, type, **options).full_message)
  end

  # Under a neutral name, and never analyzed here: the job is what opens its bytes.
  def uploaded_blob
    ActiveStorage::Blob.create_and_upload!(io: @incoming_original, filename: "upload", content_type: @incoming_original.content_type,
                                           identify: false, metadata: { identified: true, analyzed: true })
  end

  def store_original(stored_file, blob)
    earlier = model.stored_files.order(:id).to_a
    stored_file.upload = blob
    unless stored_file.save
      return Result.new(success: false, error: :invalid, error_message: stored_file.errors.full_messages.to_sentence)
    end

    earlier.each(&:release!)
    StoredFile::ProcessJob.perform_later(stored_file, stored_file.revision)
    Result.new(success: true)
  end

  def purge_images
    super
    model.stored_files.order(:id).each(&:release!)
  end
end
