require "rails_helper"

RSpec.describe "config/initializers/code_of_conduct.rb" do
  let(:code_of_conduct) { Rails.configuration.x.code_of_conduct }

  def load_initializer(enabled:)
    allow(code_of_conduct).to receive(:enabled).and_return(enabled)
    load Rails.root.join("config/initializers/code_of_conduct.rb")
  end

  it "enables for on, true, or a bare YAML on, in any case" do
    [ "on", "ON", "true" ].each do |value|
      expect(code_of_conduct).to receive(:enabled=).with(true)
      load_initializer(enabled: value)
    end
  end

  it "disables for off, false or blank" do
    [ "off", "False", "" ].each do |value|
      expect(code_of_conduct).to receive(:enabled=).with(false)
      load_initializer(enabled: value)
    end
  end

  it "refuses any other value at boot, naming the accepted ones" do
    expect { load_initializer(enabled: "maybe") }
      .to raise_error(/Invalid CODE_OF_CONDUCT: "maybe".*on, true, off, false/)
  end

  it "is off when the environment leaves it unset" do
    expect(Rails.configuration.x.code_of_conduct.enabled).to be(false)
  end
end
