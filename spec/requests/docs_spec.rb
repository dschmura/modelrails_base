require "rails_helper"

RSpec.describe "Documentation", type: :request do
  it "GET /docs renders successfully" do
    get "/docs"
    expect(response).to have_http_status(:ok)
  end

  # #734: the docs search renders through UI::SearchInput — a real search
  # control with an accessible name (the old input was type=text named only
  # by its placeholder) and the docs-search Stimulus wiring intact.
  it "renders the search box as a labelled search input with its Stimulus wiring" do
    get "/docs"
    page = Capybara.string(response.body)
    input = page.find("input[type='search'][data-docs-search-target='input']", visible: :all)
    expect(input["aria-label"]).to be_present
    expect(input["data-action"]).to include("docs-search#search")
  end

  describe "for someone signed in who has a step to finish first" do
    def code_of_conduct(required:)
      allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(required)
    end

    it "sends someone who still has to agree from a page to the code of conduct" do
      code_of_conduct(required: true)
      sign_in(create(:user))

      get "/docs"

      expect(response).to redirect_to("/code-of-conduct")
    end

    it "sends them there from the switch between audiences too, without acting on it" do
      code_of_conduct(required: true)
      sign_in(create(:user))

      patch "/docs/preference", params: { mode: "developer" }

      expect(response).to redirect_to("/code-of-conduct")
      expect(cookies[:markdowndocs_mode]).to be_blank
    end

    it "sends someone who has agreed but not finished onboarding to onboarding" do
      code_of_conduct(required: true)
      allow(TenancyConfig).to receive(:none?).and_return(true)
      sign_in(create(:user, onboarded_at: nil, code_of_conduct_accepted_at: Time.current))

      get "/docs"

      expect(response).to redirect_to("/onboarding")
    end

    it "opens for someone who has finished both" do
      code_of_conduct(required: true)
      allow(TenancyConfig).to receive(:none?).and_return(true)
      sign_in(create(:user, onboarded_at: Time.current, code_of_conduct_accepted_at: Time.current))

      get "/docs"

      expect(response).to have_http_status(:ok)
    end
  end
end
