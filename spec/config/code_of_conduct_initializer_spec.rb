require "rails_helper"

RSpec.describe "config/initializers/code_of_conduct.rb" do
  def load_initializer(raw_value)
    allow(Rails.configuration.x.code_of_conduct).to receive(:enabled).and_return(raw_value)
    load Rails.root.join("config/initializers/code_of_conduct.rb")
  end

  it "turns on for on or true, in any case" do
    [ "on", "ON", "true" ].each do |value|
      expect(Rails.configuration.x.code_of_conduct).to receive(:enabled=).with(true)
      load_initializer(value)
    end
  end

  it "turns off for off, false or blank" do
    [ "off", "False", "" ].each do |value|
      expect(Rails.configuration.x.code_of_conduct).to receive(:enabled=).with(false)
      load_initializer(value)
    end
  end

  it "refuses any other value at boot, naming the accepted ones" do
    expect { load_initializer("maybe") }
      .to raise_error(/Invalid CODE_OF_CONDUCT: "maybe".*on, true, off, false/)
  end

  it "is off when the environment leaves it unset" do
    expect(Rails.configuration.x.code_of_conduct.enabled).to be(false)
  end
end
