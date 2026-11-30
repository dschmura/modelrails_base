# frozen_string_literal: true

module CodeOfConductHelpers
  def enable_code_of_conduct
    allow(Rails.configuration.x.code_of_conduct).to receive(:enabled).and_return(true)
  end

  def signed_in_member
    member = create(:user)
    sign_in(member)
    member
  end

  def change_code_of_conduct_version(version)
    stub_const("CodeOfConduct::VERSION", version)
  end
end

RSpec.configure do |config|
  config.include CodeOfConductHelpers
end
