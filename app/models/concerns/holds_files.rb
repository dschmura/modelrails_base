# What a model holding stored files answers about them: who owns one, who sees it, who gets its original.
# The defaults query the holder's own records, never Current. See /docs/developer/stored-files.
module HoldsFiles
  extend ActiveSupport::Concern

  included do
    has_many :stored_files, as: :holder, dependent: :destroy
  end

  def stored_file_owner(stored_file) = stored_file.uploader

  def stored_file_visible_to?(user, stored_file) = user == stored_file_owner(stored_file)

  def stored_file_original_for?(user, stored_file) = user == stored_file_owner(stored_file)

  # A holder's own lower limits, e.g. { image: { size: 5.megabytes } }.
  def stored_file_limits = {}
end
