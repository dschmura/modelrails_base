class UserIdentity < Identity
  include StoredOriginal

  def image = model.avatar
  def image_original = model.avatar_original
  def source = model.avatar_source
  def available_sources = model.available_avatar_sources

  # The browser contacts gravatar.com for any address drawn, a preview included: only a saved choice gets one.
  def gravatar_url(size: 256)
    return nil unless source == "gravatar" && model.has_gravatar?
    model.gravatar_url(size: size)
  end

  private

  def original_uploader = model

  def assign_image(file) = model.avatar = file

  def write_source(value)
    # Marked as changed even when it isn't, so saving Gravatar again asks again until one is found.
    model.avatar_source_will_change! if value == "gravatar" && !model.has_gravatar?
    model.avatar_source = value
  end
end
