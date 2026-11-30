# frozen_string_literal: true

module CodeOfConductHelpers
  def enable_code_of_conduct
    allow(Rails.configuration.x.code_of_conduct).to receive(:enabled).and_return(true)
  end
end

RSpec.configure do |config|
  config.include CodeOfConductHelpers
end
