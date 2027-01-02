require "rails_helper"

RSpec.describe RequiresAgreement, type: :controller do
  controller(ApplicationController) do
    allow_unauthenticated_access
    skip_agreement_requirement only: :index

    def index = render(plain: agreement_owed?.to_s)

    def show = render(plain: [ agreement_owed?, Current.user.present? ].join(" "))
  end

  def sign_in_someone(**attributes)
    session = create(:user, **attributes).sessions.create!(user_agent: "test", ip_address: "127.0.0.1")
    cookies.signed[Authenticatable.session_cookie] = session.id
  end

  def publish_content = create(:policy_version, policy: "content", published_at: 1.hour.ago)

  it "stops someone who owes an agreement at a page, unless it says it needs none" do
    conduct_required
    sign_in_someone

    get :show, params: { id: 1 }

    expect(response).to redirect_to(policy_agreement_path).and have_http_status(:see_other)
  end

  it "opens a page that says so, which can still tell that they owe it" do
    conduct_required
    sign_in_someone

    get :index

    expect(response.body).to eq("true")
  end

  it "stops someone who owes another policy alone" do
    conduct_required
    add_content_policy
    publish_content
    sign_in_someone(code_of_conduct_accepted_at: Time.current)

    get :show, params: { id: 1 }

    expect(response).to redirect_to(policy_agreement_path).and have_http_status(:see_other)
  end

  it "asks the published versions once for all policies, though the page asks again" do
    conduct_required
    add_content_policy
    publish_content
    sign_in_someone(code_of_conduct_accepted_at: Time.current, content_policy_accepted_at: Time.current)

    queries = count_queries_touching("policy_versions") { PolicyVersion.uncached { get :show, params: { id: 1 } } }

    expect(response.body).to eq("false true")
    expect(queries).to eq(1)
  end

  it "asks nothing for a visitor" do
    conduct_required
    add_content_policy

    queries = count_queries_touching("policy_versions") { get :show, params: { id: 1 } }

    expect(response.body).to eq("false false")
    expect(queries).to eq(0)
  end

  it "leaves someone halfway through onboarding on a page open to visitors while no policy asks anyone" do
    conduct_required(false)
    add_content_policy
    allow(TenancyConfig).to receive(:none?).and_return(true)
    sign_in_someone(onboarded_at: nil)

    get :show, params: { id: 1 }

    expect(response).to have_http_status(:ok)
  end

  it "has them finish onboarding first, on such a page too, once a policy asks somebody, whoever agreed" do
    conduct_required(false)
    add_content_policy
    publish_content
    allow(TenancyConfig).to receive(:none?).and_return(true)
    sign_in_someone(onboarded_at: nil, content_policy_accepted_at: Time.current)

    get :show, params: { id: 1 }

    expect(response).to redirect_to(onboarding_path)
  end
end
