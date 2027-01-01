class CodeOfConductsController < ApplicationController
  include StandsAloneUntilAgreed

  skip_onboarding_requirement
  skip_before_action :require_code_of_conduct
  prepend_before_action { head :not_found unless Rails.configuration.x.code_of_conduct.required }

  allow_unauthenticated_access only: :show

  def show
    @version = PolicyVersion.current("code_of_conduct") || PolicyDocument.find("code_of_conduct").standard_version
  end

  def update
    Current.user.accept_code_of_conduct! unless Current.user.accepted_code_of_conduct?
    redirect_to after_authentication_url, notice: t(".agreed")
  end
end
