# Sends a signed-in person who still has to agree to the code of conduct to its page.
# Pages that must stay open until then call `skip_agreement_requirement`.
module RequiresAgreement
  extend ActiveSupport::Concern

  included do
    before_action :require_code_of_conduct
    helper_method :agreement_owed?
  end

  class_methods do
    def skip_agreement_requirement(**options)
      skip_before_action :require_code_of_conduct, **options
    end
  end

  private

  def require_code_of_conduct
    return unless Rails.configuration.x.code_of_conduct.required && agreement_owed?
    return head(:forbidden) unless request.format.html?

    # main_app, because an engine's controllers inherit this and can't name the app's routes alone.
    redirect_to main_app.code_of_conduct_path, status: :see_other
  end

  # authenticated? comes first because it loads the session, which visitors' pages skip and the layout reads the theme from.
  def agreement_owed?
    authenticated? && Rails.configuration.x.code_of_conduct.required && !Current.user.accepted_code_of_conduct?
  end
end
