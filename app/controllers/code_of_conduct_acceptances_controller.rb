class CodeOfConductAcceptancesController < ApplicationController
  skip_onboarding_requirement
  skip_code_of_conduct_requirement

  before_action { head :not_found unless CodeOfConduct.enabled? }
  before_action { redirect_to(after_agreement_path) if Current.user.accepted_code_of_conduct? }

  def new
    @agreement = CodeOfConductAgreement.new
  end

  def create
    @agreement = CodeOfConductAgreement.new(params.expect(code_of_conduct_agreement: %i[agreed version]))

    if !@agreement.current_version?
      @words_changed = true
      @agreement = CodeOfConductAgreement.new
      render :new, status: :unprocessable_content
    elsif @agreement.valid?
      Current.user.accept_code_of_conduct!(version: @agreement.version)
      redirect_to after_agreement_path, notice: t(".accepted")
    else
      render :new, status: :unprocessable_content
    end
  end

  private

  def after_agreement_path
    session.delete(:return_to_after_code_of_conduct) || after_authentication_url
  end
end
