class CodeOfConductsController < ApplicationController
  allow_unauthenticated_access
  skip_onboarding_requirement
  skip_code_of_conduct_requirement

  before_action { head :not_found unless CodeOfConduct.enabled? }

  def show
  end
end
