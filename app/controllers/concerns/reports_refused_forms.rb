# A form stopped before its action finished redirects, which to the browser looks like success. The page it lands
# on says otherwise in a header, so the form's draft is kept. See /docs/developer/form-drafts.
module ReportsRefusedForms
  extend ActiveSupport::Concern

  HEADER = "X-Form-Refused"

  private

  def process_action(*)
    super

    if response.redirect?
      flash.keep(:form_refused)
      flash[:form_refused] = true unless request.get? || request.head? || @action_finished
    elsif flash[:form_refused]
      response.set_header(HEADER, "1")
    end
  end

  def send_action(*)
    super.tap { @action_finished = true }
  end
end
