class CodeOfConductsController < ApplicationController
  include StandsAloneUntilAgreed

  skip_onboarding_requirement
  skip_agreement_requirement
  prepend_before_action { head :not_found unless Rails.configuration.x.code_of_conduct.required }

  allow_unauthenticated_access

  def show
    @version = PolicyVersion.current("code_of_conduct") || PolicyDocument.find("code_of_conduct").standard_version
  end
end
