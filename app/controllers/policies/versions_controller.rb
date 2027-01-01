module Policies
  # Public, and never says who published a version.
  class VersionsController < ApplicationController
    allow_unauthenticated_access
    skip_onboarding_requirement
    skip_before_action :require_code_of_conduct
    before_action :set_document
    rescue_from ActiveRecord::RecordNotFound, with: :not_found

    # Until someone agrees, the app's navigation and banners lead nowhere, so these pages stand alone too.
    layout -> { agreement_owed? ? "onboarding" : "application" }

    def index
      @versions = published.newest_first.to_a
      not_found if @versions.empty?
    end

    def show
      @version = published.find_by!(number: params[:number])
      @superseded = @version.number < published.maximum(:number)
    end

    private

    def set_document
      @document = PolicyDocument.find(params[:policy_key])
      not_found unless @document.available?
    end

    def published = PolicyVersion.of(@document.key)

    def agreement_owed? = authenticated? && !Current.user.accepted_code_of_conduct?

    def not_found = head(:not_found)
  end
end
