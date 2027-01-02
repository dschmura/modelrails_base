# A policy as everyone reads it. The code of conduct has a page of its own.
class PoliciesController < ApplicationController
  include StandsAloneUntilAgreed

  allow_unauthenticated_access
  skip_onboarding_requirement
  skip_agreement_requirement

  helper_method :page_of

  def index
    newest = PolicyDocument.all.index_with { |document| PolicyVersion.current_without_words(document.key) }
    @versions = newest.select { |document, version| document.visible?(version) }
  end

  def show
    @document = PolicyDocument.find(params[:key])
    published = PolicyVersion.current(@document.key)
    return head :not_found unless @document.visible?(published)

    @version = published || @document.standard_version
  end

  private

  def page_of(document)
    {
      "code_of_conduct" => code_of_conduct_path, "privacy" => privacy_policy_path, "cookies" => app_cookies_path,
      "content" => app_content_policy_path
    }.fetch(document.key)
  end
end
