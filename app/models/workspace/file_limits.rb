class Workspace < ApplicationRecord
  # What a workspace's admins lowered below the app's limits in config/stored_files.yml, stored as
  # { "pdf" => { "size" => 1_000_000 } }; { "pdf" => { "enabled" => false } } turns a kind off.
  module FileLimits
    extend ActiveSupport::Concern

    FILE_LIMIT_ERRORS = "stored_files.limits.errors".freeze

    included do
      validate :file_limits_within_the_apps_ceilings, if: :file_limits_changed?
    end

    # The workspace's value, never above the app's; false when the kind is off. Raises for a kind or key the app lacks.
    def file_limit(kind, key)
      ceilings = StoredFiles.config[kind.to_sym]
      ceiling = ceilings[key.to_sym] if ceilings.is_a?(Hash)
      raise ArgumentError, "no #{key} limit for #{kind}" unless ceiling

      own = own_file_limits.fetch(kind.to_s, {})
      return false if own["enabled"] == false

      [ ceiling, integer_limit(kind, key, own[key.to_s]) ].compact.min
    end

    private

    # Stored data is never trusted to raise: anything but an Integer is ignored, and says so in the log.
    def integer_limit(kind, key, value)
      return value if value.nil? || value.is_a?(Integer)

      Rails.logger.warn("workspace #{id}: file_limits #{kind} #{key} is not a whole number, using the app's limit")
      nil
    end

    def own_file_limits
      file_limits.is_a?(Hash) ? file_limits.deep_stringify_keys.select { |_, limits| limits.is_a?(Hash) } : {}
    end

    def file_limits_within_the_apps_ceilings
      return file_limit_error(:invalid) unless file_limits.is_a?(Hash) && file_limits.values.all?(Hash)

      own_file_limits.each do |kind, limits|
        ceilings = StoredFiles.config[kind.to_sym]
        next file_limit_error(:unknown_kind, kind: kind) unless ceilings.is_a?(Hash)

        limits.each { |key, value| check_file_limit(kind, key, value, ceilings[key.to_sym]) }
      end
    end

    # Details keep the raw kind, key and ceiling; the message, kept out of Rails' own error keys, names them. Read it with errors.messages_for(:file_limits).
    def file_limit_error(type, **details)
      errors.add(:file_limits, type, **details, message: I18n.t(type, scope: FILE_LIMIT_ERRORS, **file_limit_words(details)))
    end

    def file_limit_words(details)
      kind, key, ceiling = details.values_at(:kind, :key, :ceiling)
      words = { kind: file_limit_label(:kinds, kind) }
      words[:limit] = file_limit_label(:keys, key) if key
      words[:max] = file_limit_ceiling_words(key, ceiling) if ceiling
      words
    end

    def file_limit_label(table, name)
      path = "stored_files.limits.#{table}.#{name}"
      I18n.exists?(path) ? I18n.t(path) : name.to_s
    end

    def file_limit_ceiling_words(key, ceiling)
      return ActiveSupport::NumberHelper.number_to_human_size(ceiling) if key == "size"

      I18n.t(key, scope: "stored_files.limits.values", count: ActiveSupport::NumberHelper.number_to_delimited(ceiling))
    end

    def check_file_limit(kind, key, value, ceiling)
      return file_limit_error(:not_a_boolean, kind: kind) if key == "enabled" && ![ true, false ].include?(value)
      return if key == "enabled"
      return file_limit_error(:unknown_key, kind: kind, key: key) unless ceiling

      if !value.is_a?(Integer) then file_limit_error(:not_an_integer, kind: kind, key: key)
      elsif value < 1 then file_limit_error(:below_minimum, kind: kind, key: key)
      elsif value > ceiling then file_limit_error(:above_ceiling, kind: kind, key: key, ceiling: ceiling)
      end
    end
  end
end
