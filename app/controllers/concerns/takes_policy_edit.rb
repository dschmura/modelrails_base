# For the pages that receive what an operator wrote in a policy's editor.
module TakesPolicyEdit
  extend ActiveSupport::Concern

  included do
    before_action :set_document
    rescue_from ActiveRecord::RecordNotFound, with: -> { head :not_found }
  end

  private

  def set_document
    @document = PolicyDocument.find(params[:policy_key])
  end

  def sent_edit
    # Without a time of its own the edit would keep the one in force, which nobody chose.
    fields = sent_fields.to_h.reverse_merge(sections_attributes: {}, deleted_after: nil)
    raise ActionController::BadRequest unless fields[:based_on].to_s.match?(/\A\d+\z/)

    edit = PolicyEdit.start(@document).tap { |started| started.assign_attributes(fields) }
    raise ActionController::BadRequest unless [ nil, *edit.agreements ].include?(edit.agreement)

    edit
  rescue ArgumentError # A section's choice that the form doesn't have.
    raise ActionController::BadRequest
  end

  def sent_fields
    sections = @document.sections.to_h { |section| [ section.key, %i[choice own_text included digest] ] }
    params.expect(policy_edit: [ :based_on, :note, :agreement, :deleted_after, :keep_forever, sections_attributes: sections ])
  end
end
