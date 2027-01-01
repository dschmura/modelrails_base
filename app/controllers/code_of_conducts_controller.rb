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
    if Current.user.accepted_code_of_conduct? || Current.user.accept_code_of_conduct!(version_number: version_read)
      redirect_to after_authentication_url, notice: t(".agreed")
    else
      redirect_to code_of_conduct_path, status: :see_other, flash: { words_changed: true }
    end
  end

  private

  # A page that sends no version counts as the standard wording, which is 0.
  def version_read = params[:version].to_s.to_i
end
