# frozen_string_literal: true

# Every file that may write ActivityLog rows without record_security_event!. Two code_smells specs read this list.
# A module, because a constant inside a `describe` lands on Object and collides with other spec files.
module SecurityEventWriters
  # path => why it writes directly: best-effort and about a workspace, unless the reason says otherwise.
  # A security-tier write never belongs here; it goes through record_security_event!.
  ALLOWED = {
    "app/models/concerns/trackable.rb" =>
      "the best-effort, workspace-domain write shape itself — the concern this " \
      "whole tier distinction is documented on",
    "app/models/membership/ownership.rb" =>
      "record_ownership_demotion, reached from a callback-skipping CAS " \
      "update_all, so the concern's callbacks cannot fire for it",
    "app/controllers/application_controller.rb" =>
      "log_blocked_role_grant, which records a REFUSAL — there is no persisted " \
      "record to track, so Trackable has nothing to hang off",
    "app/models/invitation/suppression.rb" =>
      "record_suppressed_delivery — best-effort, admin-visibility, fired from " \
      "mailer callbacks where Trackable's hooks must not run (a block oracle " \
      "otherwise)",
    "app/models/policy_edit.rb" =>
      "publish — instance-level, operators only, and not best-effort: the row and " \
      "the version it names are saved together or not at all"
  }.freeze
end
