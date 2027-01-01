module Policies
  # Public, and never says who published a version.
  class VersionsController < ApplicationController
    include StandsAloneUntilAgreed

    allow_unauthenticated_access
    skip_onboarding_requirement
    skip_before_action :require_code_of_conduct
    before_action :set_document
    rescue_from ActiveRecord::RecordNotFound, with: :not_found

    def index
      @versions = published.newest_first.to_a
      not_found if @versions.empty?
    end

    def show
      @version = published.find_by!(number: params[:number])
      @current = PolicyVersion.current(@document.key)
      @superseded = @version.number < @current.number
    end

    private

    def set_document
      @document = PolicyDocument.find(params[:policy_key])
      not_found unless @document.available?
    end

    def published = PolicyVersion.of(@document.key)

    def not_found = head(:not_found)
  end
end
