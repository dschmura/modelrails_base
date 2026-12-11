class Workspace < ApplicationRecord
  # What a workspace's admins lowered below the app's limits in config/stored_files.yml, stored as
  # { "pdf" => { "size" => 1_000_000 } }; { "pdf" => { "enabled" => false } } turns a kind off.
  module FileLimits
    extend ActiveSupport::Concern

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

      [ ceiling, own[key.to_s] ].compact.min
    end

    private

    def own_file_limits
      file_limits.is_a?(Hash) ? file_limits.deep_stringify_keys.select { |_, limits| limits.is_a?(Hash) } : {}
    end

    def file_limits_within_the_apps_ceilings
      return errors.add(:file_limits, :invalid) unless file_limits.is_a?(Hash) && file_limits.values.all?(Hash)

      own_file_limits.each do |kind, limits|
        ceilings = StoredFiles.config[kind.to_sym]
        next errors.add(:file_limits, :unknown_kind, kind: kind) unless ceilings.is_a?(Hash)

        limits.each { |key, value| check_file_limit(kind, key, value, ceilings[key.to_sym]) }
      end
    end

    def check_file_limit(kind, key, value, ceiling)
      return errors.add(:file_limits, :not_a_boolean, kind: kind) if key == "enabled" && ![ true, false ].include?(value)
      return if key == "enabled"
      return errors.add(:file_limits, :unknown_key, kind: kind, key: key) unless ceiling

      if !value.is_a?(Integer) then errors.add(:file_limits, :not_an_integer, kind: kind, key: key)
      elsif value < 1 then errors.add(:file_limits, :below_minimum, kind: kind, key: key)
      elsif value > ceiling then errors.add(:file_limits, :above_ceiling, kind: kind, key: key, ceiling: ceiling)
      end
    end
  end
end
