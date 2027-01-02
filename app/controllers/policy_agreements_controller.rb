# Every policy someone still has to agree to, on one page with one button.
class PolicyAgreementsController < ApplicationController
  include StandsAloneUntilAgreed

  skip_onboarding_requirement
  skip_agreement_requirement

  def show
    if policies_owed.empty?
      flash.keep
      return redirect_to after_authentication_url
    end

    @versions = policies_owed.map { |key| PolicyVersion.current(key) || PolicyDocument.find(key).standard_version }
    @changed = changed_from(flash[:numbers_read]) if flash[:numbers_read]
  end

  def create
    numbers = numbers_read.slice(*policies_owed)
    if policies_owed.empty? || Current.user.agree_to!(numbers)
      redirect_to after_authentication_url, notice: t(".agreed")
    else
      redirect_to policy_agreement_path, status: :see_other, flash: { numbers_read: numbers }
    end
  end

  private

  def changed_from(read)
    @versions.select { |version| read.key?(version.policy) && read[version.policy] != version.number }
  end

  # A policy's key and the number of the version the page showed, or nil for anything that isn't a short number.
  def numbers_read
    sent = params.slice(:versions).permit(versions: {}).to_h.fetch(:versions, {})
    sent.transform_values { |number| number.to_s[/\A\d{1,9}\z/]&.to_i }
  end
end
