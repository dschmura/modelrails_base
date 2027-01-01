# Turns drafts on for a form: form_with(..., id: "article_form", data: form_draft).
# When to use it, and when not to: /docs/developer/form-drafts.
module FormDraftHelper
  # Lexxy sends lexxy:change instead of the browser's own events.
  FORM_DRAFT_ACTIONS = %w[
    input->form-draft#save change->form-draft#save lexxy:change->form-draft#save turbo:submit-end->form-draft#submitEnd
  ].join(" ").freeze

  def form_draft(key: nil, expires_in: nil, controller: nil, action: nil, **data)
    {
      controller: [ "form-draft", controller ].compact.join(" "),
      action: [ FORM_DRAFT_ACTIONS, action ].compact.join(" "),
      form_draft_key_value: key,
      form_draft_expires_in_hours_value: expires_in&.in_hours
    }.compact.merge(data)
  end
end
