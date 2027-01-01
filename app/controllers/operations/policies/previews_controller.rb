module Operations
  module Policies
    # Checks the text only: the note and the agreement can wait until someone publishes.
    class PreviewsController < BaseController
      include TakesPolicyEdit
      layout "application"

      def create
        authorize [ :operations, PolicyVersion ]
        @edit = sent_edit

        if @edit.valid?
          @version = @edit.to_version
        else
          render status: :unprocessable_content
        end
      end
    end
  end
end
