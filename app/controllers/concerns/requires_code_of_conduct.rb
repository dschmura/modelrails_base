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
    return unless CodeOfConduct.enabled?
    # Public pages skip authentication, so the session is loaded here or a just-signed-in visitor reaches them.
    return unless resume_session && !Current.user.accepted_code_of_conduct?
    return head(:forbidden) unless request.format.html?

    if request.get? || request.head?
      session[:return_to_after_code_of_conduct] = request.fullpath
      redirect_to new_code_of_conduct_acceptance_path
    else
      redirect_to new_code_of_conduct_acceptance_path, status: :see_other
    end
  end
end
