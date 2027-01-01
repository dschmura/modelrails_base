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

      def new
        authorize [ :operations, PolicyVersion ]
        number = params.permit(:from)[:from].presence
        from = published.find_by!(number: number) if number
        @edit = PolicyEdit.start(@document, from: from)
        @earlier = from if from && from.number < @edit.based_on
      end

      def create
        authorize [ :operations, PolicyVersion ]
        @edit = PolicyEdit.start(@document)
        fill_in(@edit)

        if (version = @edit.publish(by: Current.user))
          redirect_to operations_policies_path, notice: t(".success", number: version.number)
        else
          render :new, status: :unprocessable_content
        end
      end

      private

      def fill_in(edit)
        fields = sent_fields.to_h.reverse_merge(sections_attributes: {})
        raise ActionController::BadRequest unless fields[:based_on].to_s.match?(/\A\d+\z/)
        raise ActionController::BadRequest unless [ nil, *PolicyEdit::AGREEMENTS ].include?(fields[:agreement])

        edit.assign_attributes(fields)
      rescue ArgumentError # A section's choice that the form doesn't have.
        raise ActionController::BadRequest
      end

      def sent_fields
        sections = @document.sections.to_h { |section| [ section.key, %i[choice own_text included] ] }
        params.expect(policy_edit: [ :based_on, :note, :agreement, sections_attributes: sections ])
      end

      def set_document
        @document = PolicyDocument.find(params[:policy_key])
      end

      def published = PolicyVersion.of(@document.key)
    end
  end
end
