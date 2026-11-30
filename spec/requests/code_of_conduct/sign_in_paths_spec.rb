require "rails_helper"

RSpec.describe "Every way in leads to the code of conduct", type: :request do
  def oauth_hash_for(provider, email)
    OmniAuth::AuthHash.new(
      provider: provider.to_s, uid: "conduct-#{provider}",
      info: { email: email, first_name: "Robin", last_name: "Quill" },
      credentials: { token: "mock_token", refresh_token: "mock_refresh", expires_at: 1.hour.from_now.to_i }
    )
  end

  it "asks a new account from email-link sign-up on its very next page" do
    enable_code_of_conduct
    allow(Rails.configuration.x.signup).to receive(:mode).and_return(:open)
    token = MagicLinkToken.create_for_email("conduct-new@example.com")

    post magic_link_callback_path(token: token), params: { user: { first_name: "Robin", last_name: "Quill" } }
    follow_redirect!

    expect(response).to redirect_to(new_code_of_conduct_acceptance_path)
  end

  it "asks a new account from every registered sign-in provider on its very next page" do
    enable_code_of_conduct
    allow(Rails.configuration.x.signup).to receive(:mode).and_return(:open)
    providers = Rails.configuration.x.oauth_providers.keys
    expect(providers).not_to be_empty

    providers.each do |provider|
      OmniAuth.config.mock_auth[provider] = oauth_hash_for(provider, "conduct-#{provider}@example.com")

      get "/auth/#{provider}/callback"
      follow_redirect!

      expect(response).to redirect_to(new_code_of_conduct_acceptance_path), "#{provider} skipped the agreement"
      delete session_path
    end
  end

  it "asks an existing account signing in by email link on its very next page" do
    enable_code_of_conduct
    member = create(:user)
    token = MagicLinkToken.create_for_email(member.email_address)

    post magic_link_callback_session_path(magic_link_callback_token: token)
    follow_redirect!

    expect(response).to redirect_to(new_code_of_conduct_acceptance_path)
  end

  it "leaves the sign-in page alone for someone not signed in" do
    enable_code_of_conduct

    get new_session_path

    expect(response).to have_http_status(:ok)
  end
end
