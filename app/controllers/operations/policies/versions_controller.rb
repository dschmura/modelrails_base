module Operations
  module Policies
    # Operators can read a version while its public page is closed.
    class VersionsController < BaseController
      before_action :set_document
      rescue_from ActiveRecord::RecordNotFound, with: -> { head :not_found }

      def show
        @version = published.find_by!(number: params[:number])
        authorize [ :operations, @version ]
        @state = :superseded if @version.number < published.maximum(:number)
      end

      private

      def set_document
        @document = PolicyDocument.find(params[:policy_key])
      end

      def published = PolicyVersion.of(@document.key)
    end
  end
end
