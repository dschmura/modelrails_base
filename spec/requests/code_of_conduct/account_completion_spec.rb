require "rails_helper"

RSpec.describe "Code of conduct on OAuth sign-up", type: :request do
  let(:registrant) { User.find_by(email_address: "oauth-conduct@example.com") }

  before do
    allow(Rails.configuration.x.signup).to receive(:mode).and_return(:open)
    OmniAuth.config.mock_auth[:google_oauth2] = OmniAuth::AuthHash.new(
      provider: "google", uid: "conduct-1",
      info: { email: "oauth-conduct@example.com", first_name: "Robin", last_name: "Provider" },
      credentials: { token: "mock_token", refresh_token: "mock_refresh", expires_at: 1.hour.from_now.to_i }
    )
  end

  def sign_up_with_a_provider
    get "/auth/google_oauth2/callback"
  end

  context "with the switch off" do
    it "lets the new account straight in" do
      sign_up_with_a_provider
      get edit_settings_profile_path

      expect(registrant).not_to be_awaiting_completion
      expect(response).to have_http_status(:ok)
    end

    it "has no completion step or code page" do
      sign_up_with_a_provider

      get code_of_conduct_path
      expect(response).to have_http_status(:not_found)
    end
  end

  context "with the switch on" do
    before { enable_code_of_conduct }

    it "sends a new account from every registered provider to complete itself" do
      providers = Rails.configuration.x.oauth_providers.keys
      expect(providers).not_to be_empty

      providers.each_with_index do |provider, index|
        email = "conduct-#{provider}@example.com"
        OmniAuth.config.mock_auth[provider] = OmniAuth::AuthHash.new(
          provider: provider.to_s, uid: "conduct-#{index}",
          info: { email: email, first_name: "Robin", last_name: "Provider" },
          credentials: { token: "mock_token", refresh_token: "mock_refresh", expires_at: 1.hour.from_now.to_i }
        )

        get "/auth/#{provider}/callback"

        expect(response).to redirect_to(account_completion_path), "#{provider} skipped the step"
        expect(User.find_by(email_address: email)).to be_awaiting_completion
        delete session_path
      end
    end

    it "sends the new account to complete itself from any page, then back to where it was going" do
      sign_up_with_a_provider
      expect(registrant).to be_awaiting_completion
      expect(response).to redirect_to(account_completion_path)

      get edit_settings_profile_path
      expect(response).to redirect_to(account_completion_path)

      get account_completion_path
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("input[name='user[first_name]']")["value"]).to eq("Robin")
      expect(page.at_css("input[type=checkbox][name='user[code_of_conduct]']")).to be_present

      patch account_completion_path, params: { user: { first_name: "Robin", last_name: "Quill", code_of_conduct: "1" } }

      expect(response).to redirect_to(edit_settings_profile_path)
      expect(flash[:notice]).to eq(I18n.t("account_completions.update.completed"))
      expect(registrant.reload).to have_attributes(last_name: "Quill", awaiting_completion: false)
      expect(registrant.code_of_conduct_acceptances.pluck(:version)).to eq([ CodeOfConduct::VERSION ])
    end

    it "refuses a missing tick box and keeps the gate shut" do
      sign_up_with_a_provider

      patch account_completion_path, params: { user: { first_name: "Robin", last_name: "Quill" } }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include(CGI.escapeHTML(I18n.t("activerecord.errors.models.user.attributes.code_of_conduct.accepted")))
      get edit_settings_profile_path
      expect(response).to redirect_to(account_completion_path)
    end

    it "answers a request that isn't a page with 403 rather than letting it through" do
      sign_up_with_a_provider

      get edit_settings_profile_path, as: :json

      expect(response).to have_http_status(:forbidden)
    end

    it "keeps signing out and the code page open" do
      sign_up_with_a_provider

      get code_of_conduct_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("code_of_conducts.text.expected.heading"))

      delete session_path
      expect(response).to redirect_to(new_session_path)
    end

    it "sends a completed account on from the step, and a repeated submit records nothing twice" do
      sign_up_with_a_provider
      params = { user: { first_name: "Robin", last_name: "Quill", code_of_conduct: "1" } }
      patch account_completion_path, params: params

      patch account_completion_path, params: params
      expect(response).to redirect_to(root_path)
      get account_completion_path
      expect(response).to redirect_to(root_path)
      expect(registrant.code_of_conduct_acceptances.count).to eq(1)
    end

    it "leaves accounts made before the switch, and provider links to them, alone" do
      existing = create(:user, email_address: "oauth-conduct@example.com")

      sign_up_with_a_provider
      get edit_settings_profile_path

      expect(existing.reload).not_to be_awaiting_completion
      expect(response).to have_http_status(:ok)
    end
  end
end
