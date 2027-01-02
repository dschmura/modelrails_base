# What a policy can say about this app without anyone typing it in, by the name used in its text.
module PolicyFacts
  # Worth offering only in a policy that is about them.
  TIMES = %w[deleted_after backups_kept changes_kept].freeze

  class << self
    # deleted_after is a number of days, forever, or nil when it can't be read.
    def current(deleted_after: DeletedRetention.in_force)
      {
        "app_name" => I18n.t!("application.name", locale: I18n.default_locale),
        "operator_contact" => Operator.contact,
        "deleted_after" => time(deleted_state(deleted_after), deleted_after),
        "backups_kept" => time(backups_state, backup_days),
        "changes_kept" => I18n.t!("policy_documents.facts.months", locale: I18n.default_locale, count: months_of_changes)
      }
    end

    # Which of its wordings a sentence about it takes. Nil when the app doesn't have it.
    def state(name, **chosen)
      case name
      when "deleted_after" then deleted_state(chosen.fetch(:deleted_after) { DeletedRetention.in_force })
      when "backups_kept" then backups_state
      when "passwords" then User.passwords_enabled?
      when "backup_bucket" then backups_in_bucket?
      when "optional_cookies" then CookieList.optional?
      when "only_needed_cookies" then !CookieList.optional?
      when "operator_contact" then Operator.contact
      when "no_operator_contact" then Operator.contact.blank?
      else current(**chosen).fetch(name)
      end
    end

    private

    def deleted_state(time)
      return "unreadable" unless time

      time == PolicyVersion::FOREVER ? "forever" : "days"
    end

    def backups_state
      destination = DatabaseBackup.destination or return
      return "days" if destination.retention

      backups_in_bucket? ? "limited" : "unreadable"
    end

    def backups_in_bucket? = DatabaseBackup.destination.is_a?(DatabaseBackup::Bucket)

    def months_of_changes = ActivityLogRetentionSweepJob::RETENTION_WINDOW.in_months.ceil

    def backup_days = DatabaseBackup.destination&.retention&.in_days&.to_i

    # No words for an unreadable time, since nothing is being deleted, or for a bucket's rule nobody told the app about.
    def time(state, days)
      return unless %w[days forever].include?(state)

      I18n.t!("policy_documents.facts.#{state}", locale: I18n.default_locale, **(state == "days" ? { count: days } : {}))
    end
  end
end
