# A reader's page carries no attachment url or filename. Runs after Lexxy sets its list; the editor's own HTML skips this sanitizer.
Rails.application.config.after_initialize do
  allowed = ActionText::ContentHelper.allowed_attributes || Class.new.include(ActionText::ContentHelper).new.sanitizer_allowed_attributes
  ActionText::ContentHelper.allowed_attributes = allowed - %w[url filename]
end
