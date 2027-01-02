require "rails_helper"

RSpec.describe RequiresAgreement, type: :controller do
  controller(ApplicationController) do
    skip_agreement_requirement only: :index

    def index = render(plain: agreement_owed?.to_s)

    def show = render(plain: "shown")
  end

  def sign_in_someone_who_owes_agreement
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(true)
    session = create(:user).sessions.create!(user_agent: "test", ip_address: "127.0.0.1")
    cookies.signed[Authenticatable.session_cookie] = session.id
  end

  it "stops them at a page, unless it says it needs no agreement" do
    sign_in_someone_who_owes_agreement

    get :show, params: { id: 1 }

    expect(response).to redirect_to(code_of_conduct_path)
  end

  it "opens a page that says so, which can still tell that they owe it" do
    sign_in_someone_who_owes_agreement

    get :index

    expect(response.body).to eq("true")
  end
end
