# A stored file's holder decides; this only asks it. See /docs/developer/stored-files.
class StoredFilePolicy < ApplicationPolicy
  def show? = record.visible_to?(user)

  def original? = record.original_for?(user)

  def preview? = record.uploaded? && record.uploader_id == user&.id

  # Only the owner chooses which details others see, while they may still see it; a re-homed file has no owner.
  def update? = !user.nil? && record.owner == user && record.visible_to?(user)
end
