# Change VERSION whenever the words in config/locales/en/code_of_conduct.en.yml change: everyone is asked again.
module CodeOfConduct
  VERSION = "2026-11-30.1".freeze

  class StaleVersion < StandardError; end

  def self.enabled?
    Rails.configuration.x.code_of_conduct.enabled
  end
end
