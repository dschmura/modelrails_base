module Operations
  module Policies
    # Operators can read versions while the public pages are closed.
    class VersionsController < BaseController
      include TakesPolicyEdit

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

      def new
        authorize [ :operations, PolicyVersion ]
        number = params.permit(:from)[:from].presence
        from = published.find_by!(number: number) if number
        @edit = PolicyEdit.start(@document, from: from)
        @earlier = from if from && from.number < @edit.based_on
      end

      def create
        authorize [ :operations, PolicyVersion ]
        @edit = sent_edit

        if (version = @edit.publish(by: Current.user))
          redirect_to operations_policies_path, notice: t(".success", number: version.number)
        else
          render :new, status: :unprocessable_content
        end
      end

      private

      def published = PolicyVersion.of(@document.key)
    end
  end
end
