# A policy as everyone reads it. The code of conduct has its own page, where people also agree to it.
class PoliciesController < ApplicationController
  include StandsAloneUntilAgreed

  allow_unauthenticated_access
  skip_onboarding_requirement
  skip_before_action :require_code_of_conduct

  def show
    @document = PolicyDocument.find(params[:key])
    @version = PolicyVersion.current(@document.key) || @document.standard_version
  end
end
