# Every policy someone still has to agree to, on one page.
class PolicyAgreementsController < ApplicationController
  include StandsAloneUntilAgreed

  skip_onboarding_requirement
  skip_agreement_requirement

  def show
    return redirect_to after_authentication_url if policies_owed.empty?

    @versions = policies_owed.map { |key| PolicyVersion.current(key) || PolicyDocument.find(key).standard_version }
  end
end
