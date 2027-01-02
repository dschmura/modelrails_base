# frozen_string_literal: true

# Every cookie people can get here, and how to add one: /docs/developer/security (Cookie classification).
# After boot, because Rails names its own session cookie late. A length someone can change is read when asked for.
Rails.application.config.after_initialize do
  Rails.application.config.cookie_classification = {
    session_id: {
      category: :necessary,
      reason: "authentication session",
      words: "session_id",
      lasts: -> { Session.absolute_timeout }
    },
    Rails.application.config.session_options[:key].to_sym => {
      category: :necessary,
      reason: "Rails' encrypted session cookie: flash messages and short-lived flow state " \
              "(pending join/invitation tokens, post-auth redirect target)",
      words: "rails_session",
      lasts: -> { Rails.application.config.session_options[:expire_after]&.seconds }
    },
    biscuit_consent: {
      category: :necessary,
      reason: "the consent record itself",
      words: "biscuit_consent",
      lasts: -> { Biscuit.configuration.cookie_expires_days.days }
    },
    theme: {
      category: :necessary,
      reason: "display choice made through a control; no identifier; first-party",
      words: "theme",
      lasts: 1.year
    },
    sidebar_collapsed: {
      category: :necessary,
      reason: "layout choice made through a control; no identifier; first-party",
      words: "sidebar_collapsed",
      lasts: 1.year
    },
    markdowndocs_mode: {
      category: :necessary,
      reason: "choice of help pages made through a control; no identifier; first-party",
      words: "markdowndocs_mode",
      lasts: 1.year
    }
  }.freeze
end

Biscuit.configure do |config|
  config.categories = {
    necessary:   { required: true },
    analytics:   { required: false },
    preferences: { required: false },
    marketing:   { required: false }
  }

  config.cookie_name = "biscuit_consent"
  config.cookie_expires_days = 365
  config.cookie_same_site = "Lax"
  config.position = :bottom
  config.privacy_policy_url = "/cookies"
end
