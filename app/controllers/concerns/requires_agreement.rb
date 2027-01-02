# Sends a signed-in person who still has to agree to a policy to where they can.
# Pages that must stay open until then call `skip_agreement_requirement`.
module RequiresAgreement
  extend ActiveSupport::Concern

  included do
    before_action :require_agreement
    helper_method :agreement_owed?
  end

  class_methods do
    def skip_agreement_requirement(**options)
      skip_before_action :require_agreement, **options
    end
  end

  private

  # Pages open to visitors haven't loaded the session. Loading it has the onboarding check stop people there too,
  # so it is loaded only once some policy asks.
  def require_agreement
    return unless may_be_signed_in? && policies_asking.any? && agreement_owed?
    return head(:forbidden) unless request.format.html?

    flash.keep
    # main_app, because an engine's controllers inherit this and can't name the app's routes alone.
    redirect_to main_app.policy_agreement_path, status: :see_other
  end

  def agreement_owed? = policies_owed.any?

  # authenticated? comes first because it loads the session, which the layout reads the theme from.
  def policies_owed
    return [] unless authenticated?

    @policies_owed ||= Current.user.policies_owed(policies_asking)
  end

  def policies_asking = @policies_asking ||= User.policies_asking

  def may_be_signed_in? = Current.session.present? || cookies.key?(Authenticatable.session_cookie)
end
