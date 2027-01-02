# Until someone agrees, the app's navigation and most banners lead nowhere, so the page is shown without them.
module StandsAloneUntilAgreed
  extend ActiveSupport::Concern

  included do
    layout -> { agreement_owed? ? "onboarding" : "application" }
  end
end
