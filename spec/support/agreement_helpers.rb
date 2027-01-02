module AgreementHelpers
  def conduct_required(required = true)
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(required)
  end

  # Where someone who still has to agree to something is sent. Written out, since a route's name leads elsewhere inside /docs.
  def agreement_page = "/policies/agreement"

  # For the code of conduct and the content policy, in that order.
  def dates_agreed_by(member) = member.reload.values_at(:code_of_conduct_accepted_at, :content_policy_accepted_at)
end

RSpec.configure do |config|
  config.include AgreementHelpers
end
