# frozen_string_literal: true

# Every cookie people can get here, and why it needs consent or doesn't: /docs/developer/security (Cookie classification).
# After boot, because Rails names its own session cookie late.
Rails.application.config.after_initialize do
  Rails.application.config.cookie_classification = {
    session_id: { category: :necessary, reason: "authentication session" },
    Rails.application.config.session_options[:key].to_sym => {
      category: :necessary,
      reason: "Rails' encrypted session cookie: CSRF token, flash messages, and short-lived flow " \
              "state (pending join/invitation tokens, post-auth redirect target)"
    },
    biscuit_consent: { category: :necessary, reason: "the consent record itself" },
    theme: { category: :necessary, reason: "display choice made through a control; no identifier; first-party" },
    sidebar_collapsed: { category: :necessary, reason: "layout choice made through a control; no identifier; first-party" },
    markdowndocs_mode: { category: :necessary, reason: "choice of help pages made through a control; no identifier; first-party" }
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
  config.privacy_policy_url = "/privacy"
end
