# A bare YAML `on` in deploy.yml reaches ENV as "true", so both spellings count.
values = { "on" => true, "true" => true, "off" => false, "false" => false, "" => false }
enabled = Rails.configuration.x.code_of_conduct.enabled
unless enabled.in?([ true, false ])
  Rails.configuration.x.code_of_conduct.enabled = values.fetch(enabled.to_s.strip.downcase) do
    raise "Invalid CODE_OF_CONDUCT: #{enabled.inspect}. Must be one of: on, true, off, false (or blank for off)"
  end
end
