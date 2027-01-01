# What a policy can say about this app without anyone typing it in, by the name used in its text.
module PolicyFacts
  class << self
    def current
      {
        "app_name" => I18n.t!("application.name", locale: I18n.default_locale),
        "operator_contact" => Operator.contact,
        "deleted_after" => deleted_after,
        "backups_kept" => backups_kept
      }
    end

    private

    def deleted_after
      days = DeletedRetention.days
      return in_days(days) if days

      DeletedRetention.problem ? words("unset") : words("forever")
    end

    # Nil with backups off.
    def backups_kept
      case destination = DatabaseBackup.destination
      when DatabaseBackup::Folder then destination.retention ? in_days(destination.retention.in_days.to_i) : words("unset")
      when DatabaseBackup::Bucket then words("storage_provider")
      end
    end

    def in_days(count) = words("days", count: count)

    def words(key, **values) = I18n.t!("policy_documents.facts.#{key}", locale: I18n.default_locale, **values)
  end
end
