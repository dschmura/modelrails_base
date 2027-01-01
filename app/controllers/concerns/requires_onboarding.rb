# Under WORKSPACE_ON_SIGNUP=none, sends a signed-in user who hasn't finished onboarding to the wizard.
# Controllers that must stay reachable until then call `skip_onboarding_requirement`.
module RequiresOnboarding
  extend ActiveSupport::Concern

  included do
    before_action :require_onboarding
  end

  class_methods do
    def skip_onboarding_requirement(**options)
      skip_before_action :require_onboarding, **options
    end
  end

  private

  def require_onboarding
    return unless TenancyConfig.none?
    return unless Current.user && !Current.user.onboarded?
    # Only funnel page navigations. Background XHR/JSON requests (e.g. the
    # timezone beacon PATCH fired by the layout Stimulus controller) must pass
    # through — redirect_to preserves the HTTP method, so a PATCH redirect into
    # OnboardingsController#update would prematurely mark the user onboarded.
    return unless request.format.html?

    redirect_to main_app.onboarding_path
  end
end
