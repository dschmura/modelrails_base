module Operations
  module Policies
    # Operators can read versions while the public pages are closed.
    class VersionsController < BaseController
      before_action :set_document
      rescue_from ActiveRecord::RecordNotFound, with: -> { head :not_found }

      def index
        authorize [ :operations, PolicyVersion ]
        @versions = published.newest_first.to_a
      end

      def show
        @version = published.find_by!(number: params[:number])
        authorize [ :operations, @version ]
        @current_number = published.maximum(:number)
        @state = :superseded if @version.number < @current_number
      end

      private

      def set_document
        @document = PolicyDocument.find(params[:policy_key])
      end

      def published = PolicyVersion.of(@document.key)
    end
  end
end
