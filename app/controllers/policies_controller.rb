# A policy as everyone reads it. The code of conduct has its own page, where people also agree to it.
class PoliciesController < ApplicationController
  include StandsAloneUntilAgreed

  allow_unauthenticated_access
  skip_onboarding_requirement
  skip_before_action :require_code_of_conduct

  helper_method :page_of

  def index
    documents = PolicyDocument.all.select(&:available?)
    @versions = documents.index_with { |document| PolicyVersion.current_without_words(document.key) }
  end

  def show
    @document = PolicyDocument.find(params[:key])
    @version = PolicyVersion.current(@document.key) || @document.standard_version
  end

  private

  def page_of(document)
    { "code_of_conduct" => code_of_conduct_path, "privacy" => privacy_policy_path, "cookies" => cookie_policy_path }.fetch(document.key)
  end
end
