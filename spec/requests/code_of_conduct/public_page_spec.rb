require "rails_helper"

RSpec.describe "The code of conduct page", type: :request do
  it "is readable without signing in, naming its version" do
    enable_code_of_conduct

    get code_of_conduct_path

    expect(response).to have_http_status(:ok)
    expect(Capybara.string(response.body).find("main")).to have_text(I18n.t("code_of_conducts.text.expected.heading"))
    expect(Capybara.string(response.body).find("main")).to have_text(I18n.t("code_of_conducts.show.version", version: CodeOfConduct::VERSION))
  end

  it "fills in the app's own name" do
    enable_code_of_conduct

    get code_of_conduct_path

    expect(Capybara.string(response.body).find("main")).to have_text(I18n.t("application.name"))
    expect(response.body).not_to include("%{")
  end

  it "does not exist while the setting is off" do
    get code_of_conduct_path

    expect(response).to have_http_status(:not_found)
  end
end
