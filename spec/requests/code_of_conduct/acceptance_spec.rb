require "rails_helper"

RSpec.describe "Agreeing to the code of conduct", type: :request do
  def signed_in_member
    member = create(:user)
    sign_in(member)
    member
  end

  def agree(agreed: "1", version: CodeOfConduct::VERSION)
    post code_of_conduct_acceptance_path, params: { code_of_conduct_agreement: { agreed:, version: } }
  end

  def refusal_message
    I18n.t("activemodel.errors.models.code_of_conduct_agreement.attributes.agreed.accepted")
  end

  it "does not exist, and records nothing, while the setting is off" do
    member = signed_in_member

    get new_code_of_conduct_acceptance_path
    expect(response).to have_http_status(:not_found)

    post code_of_conduct_acceptance_path, params: { code_of_conduct_agreement: { agreed: "1", version: CodeOfConduct::VERSION } }
    expect(response).to have_http_status(:not_found)
    expect(member.code_of_conduct_acceptances).to be_empty
  end

  it "shows the words and a tick box carrying the current version" do
    enable_code_of_conduct
    signed_in_member

    get new_code_of_conduct_acceptance_path

    page = Capybara.string(response.body)
    expect(page).to have_text(I18n.t("code_of_conducts.text.expected.heading"))
    expect(page).to have_unchecked_field(I18n.t("code_of_conduct_acceptances.new.label"))
    expect(page).to have_field("code_of_conduct_agreement[version]", type: :hidden, with: CodeOfConduct::VERSION)
  end

  it "records the agreement and goes to the usual home when nothing was waiting" do
    enable_code_of_conduct
    member = signed_in_member

    agree

    expect(response).to redirect_to(root_path)
    expect(flash[:notice]).to eq(I18n.t("code_of_conduct_acceptances.create.accepted"))
    expect(member.reload.accepted_code_of_conduct?).to be(true)
  end

  it "refuses an unticked box, saying what to do" do
    enable_code_of_conduct
    member = signed_in_member

    agree(agreed: "0")

    expect(response).to have_http_status(:unprocessable_content)
    expect(Capybara.string(response.body)).to have_text(refusal_message)
    expect(member.code_of_conduct_acceptances).to be_empty
  end

  it "treats a missing tick box as unticked" do
    enable_code_of_conduct
    member = signed_in_member

    post code_of_conduct_acceptance_path, params: { code_of_conduct_agreement: { version: CodeOfConduct::VERSION } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(member.code_of_conduct_acceptances).to be_empty
  end

  it "shows the new words instead of recording old ones the page was opened with" do
    enable_code_of_conduct
    member = signed_in_member

    agree(version: "1999-01-01.1")

    expect(response).to have_http_status(:unprocessable_content)
    expect(Capybara.string(response.body)).to have_text(I18n.t("code_of_conduct_acceptances.new.changed"))
    expect(Capybara.string(response.body)).to have_field("code_of_conduct_agreement[version]", type: :hidden, with: CodeOfConduct::VERSION)
    expect(member.code_of_conduct_acceptances).to be_empty
  end

  it "sends an account that already agreed on its way, and a repeated submit records nothing twice" do
    enable_code_of_conduct
    member = signed_in_member
    agree

    agree
    expect(response).to redirect_to(root_path)
    get new_code_of_conduct_acceptance_path
    expect(response).to redirect_to(root_path)
    expect(member.code_of_conduct_acceptances.count).to eq(1)
  end

  it "loads for an account that has neither agreed nor finished onboarding" do
    enable_code_of_conduct
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:none)
    member = create(:user, onboarded_at: nil)
    sign_in(member)

    get new_code_of_conduct_acceptance_path

    expect(response).to have_http_status(:ok)
  end
end
