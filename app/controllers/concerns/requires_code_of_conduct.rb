# Every skip of this gate is listed, with its reason, in spec/code_smells/code_of_conduct_gate_skips_are_reviewed_spec.rb.
module RequiresCodeOfConduct
  extend ActiveSupport::Concern

  included do
    before_action :require_code_of_conduct
  end

  class_methods do
    def skip_code_of_conduct_requirement(**options)
      skip_before_action :require_code_of_conduct, **options
    end
  end

  private

  def require_code_of_conduct
    return unless CodeOfConduct.enabled? && Current.user && !Current.user.accepted_code_of_conduct?
    # format.html? is also true for Turbo's text/vnd.turbo-stream.html, which must not act before agreeing.
    return head(:forbidden) unless request.format.symbol == :html

    session[:return_to_after_code_of_conduct] = request.fullpath if request.get? || request.head?
    redirect_to new_code_of_conduct_acceptance_path
  end
end
