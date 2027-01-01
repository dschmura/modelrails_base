# Until someone agrees, the app's navigation and most banners lead nowhere, so the page is shown without them.
module StandsAloneUntilAgreed
  extend ActiveSupport::Concern

  included do
    layout -> { agreement_owed? ? "onboarding" : "application" }
    helper_method :agreement_owed?
  end

  private

  # authenticated? comes first because it loads the session, which the layout reads the theme from.
  def agreement_owed?
    authenticated? && Rails.configuration.x.code_of_conduct.required && !Current.user.accepted_code_of_conduct?
  end
end
