require "rails_helper"

RSpec.describe "The code of conduct gate", type: :request do
  it "lets everyone through while the setting is off" do
    signed_in_member

    get edit_settings_profile_path

    expect(response).to have_http_status(:ok)
  end

  it "sends an existing account that hasn't agreed to the agreement page" do
    enable_code_of_conduct
    signed_in_member

    get edit_settings_profile_path

    expect(response).to redirect_to(new_code_of_conduct_acceptance_path)
  end

  it "returns them to the page they were heading for once they agree" do
    enable_code_of_conduct
    signed_in_member
    get edit_settings_profile_path

    post code_of_conduct_acceptance_path, params: { code_of_conduct_agreement: { agreed: "1", version: CodeOfConduct::VERSION } }

    expect(response).to redirect_to(edit_settings_profile_path)
  end

  it "lets an account through once it has agreed to the current words" do
    enable_code_of_conduct
    member = signed_in_member
    member.accept_code_of_conduct!(version: CodeOfConduct::VERSION)

    get edit_settings_profile_path

    expect(response).to have_http_status(:ok)
  end

  it "asks again when the words change" do
    enable_code_of_conduct
    member = signed_in_member
    member.accept_code_of_conduct!(version: CodeOfConduct::VERSION)
    change_code_of_conduct_version("2099-01-01.1")

    get edit_settings_profile_path

    expect(response).to redirect_to(new_code_of_conduct_acceptance_path)
  end

  it "sends a Turbo form submission to the agreement page without acting on it" do
    enable_code_of_conduct
    member = signed_in_member
    first_name = member.first_name

    patch settings_profile_path, params: { user: { first_name: "Changed" } }, as: :turbo_stream

    expect(response).to redirect_to(new_code_of_conduct_acceptance_path)
    expect(response).to have_http_status(:see_other)
    expect(member.reload.first_name).to eq(first_name)
  end

  it "refuses a request that isn't for a page at all" do
    enable_code_of_conduct
    member = signed_in_member
    first_name = member.first_name

    patch settings_profile_path, params: { user: { first_name: "Changed" } }, as: :json

    expect(response).to have_http_status(:forbidden)
    expect(member.reload.first_name).to eq(first_name)
  end

  it "keeps signing out and the public code open" do
    enable_code_of_conduct
    signed_in_member

    get code_of_conduct_path
    expect(response).to have_http_status(:ok)

    delete session_path
    expect(response).to redirect_to(new_session_path)
  end
end
