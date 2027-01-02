class User < ApplicationRecord
  # A user's picture: an upload, their initials, or their Gravatar. Nothing asks gravatar.com
  # until Gravatar is chosen: the question itself hands over a hash of the address.
  module Avatar
    extend ActiveSupport::Concern

    included do
      include CleansPictures

      has_one_attached :avatar
      has_one_attached :avatar_original

      before_update :forget_gravatar_answer, if: :will_save_change_to_email_address?
      after_update_commit :check_gravatar_later, if: :gravatar_question_raised?

      validates :avatar_source, inclusion: { in: %w[upload gravatar initials] }
      # ApplicationRecord's constant: lexical lookup from inside this module sees User's own
      # constants but not User's ancestors'.
      validates :avatar,
        content_type: ApplicationRecord::IMAGE_CONTENT_TYPES,
        size: { less_than: 5.megabytes }
      validates :avatar_original,
        content_type: ApplicationRecord::IMAGE_CONTENT_TYPES,
        size: { less_than: 10.megabytes }
      validates :primary_color, inclusion: { in: 0..360 }, allow_nil: true
    end

    def avatar=(attachable)
      assign_clean_picture(:avatar, attachable) { super(it) }
    end

    def gravatar_url(size: 128)
      return nil if email_address.blank?

      hash = Digest::SHA256.hexdigest(EmailNormalizer.normalize(email_address))
      "https://www.gravatar.com/avatar/#{hash}?s=#{size}&d=404"
    end

    def available_avatar_sources
      %w[upload gravatar initials]
    end

    private

    def forget_gravatar_answer
      self.has_gravatar = false
    end

    def check_gravatar_later
      CheckGravatarJob.perform_later(self)
    end

    def gravatar_question_raised?
      avatar_source == "gravatar" && (saved_change_to_avatar_source? || saved_change_to_email_address?)
    end
  end
end
