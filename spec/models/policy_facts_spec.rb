require "rails_helper"

RSpec.describe PolicyFacts do
  def with_app_name(locale, name)
    available = I18n.available_locales
    I18n.available_locales = available | [ locale ]
    I18n.backend.store_translations(locale, application: { name: name })
    yield
  ensure
    I18n.available_locales = available
    I18n.backend.reload!
  end

  it "holds the app's name and how to reach its operator" do
    allow(Rails.configuration.x.operator).to receive(:contact).and_return("conduct@example.org")

    facts = described_class.current

    expect(facts).to eq("app_name" => I18n.t("application.name"), "operator_contact" => "conduct@example.org")
  end

  it "keeps the contact's place when none is set" do
    allow(Rails.configuration.x.operator).to receive(:contact).and_return(nil)

    facts = described_class.current

    expect(facts).to include("operator_contact" => nil)
  end

  it "reads the default locale while another is active" do
    name = I18n.t("application.name", locale: I18n.default_locale)

    with_app_name(:fr, "#{name} en français") do
      I18n.with_locale(:fr) { expect(described_class.current["app_name"]).to eq(name) }
    end
  end
end
