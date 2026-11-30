class CodeOfConductsController < ApplicationController
  allow_unauthenticated_access
  skip_onboarding_requirement

  before_action { head :not_found unless CodeOfConduct.enabled? }

  def show
  end
end
