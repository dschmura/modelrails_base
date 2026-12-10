class WorkspaceIdentity < Identity
  include StoredOriginal

  # by: the admin saving a new logo original, who becomes its stored file's uploader.
  def initialize(model, by: nil)
    super(model)
    @by = by
  end

  def image = model.logo
  def image_original = model.logo_original
  def source = model.logo_source
  def available_sources = model.available_logo_sources

  private

  def original_uploader = @by || raise(ArgumentError, "a new logo original needs its uploader: WorkspaceIdentity.new(workspace, by: user)")
  def original_workspace = model

  def assign_image(file) = model.logo = file
  def write_source(value) = model.logo_source = value
  def write_name(value) = model.name = value
end
