# Changing the words (config/locales/en/code_of_conduct.en.yml) means a new VERSION, so each agreement on
# record names the words agreed to. See /docs/developer/users-and-workspaces#code-of-conduct.
module CodeOfConduct
  VERSION = "2026-11-30.1".freeze

  def self.enabled?
    Rails.configuration.x.code_of_conduct.enabled
  end

  def self.contact
    Rails.configuration.x.operator.contact.presence
  end

  def self.contact_href
    case contact
    when URI::MailTo::EMAIL_REGEXP then "mailto:#{contact}"
    when %r{\Ahttps?://\S+\z} then contact
    end
  end
end
