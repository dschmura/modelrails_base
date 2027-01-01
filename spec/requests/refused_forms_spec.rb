require "rails_helper"

# The browser deletes a form's draft once the form is accepted, and a redirect alone looks like that.
RSpec.describe "A form the app refused", type: :request do
  def refused? = response.headers["X-Form-Refused"] == "1"

  it "says so on the sign-in page when the session had ended" do
    user = create(:user)
    sign_in(user)
    user.sessions.delete_all

    patch settings_profile_path, params: { user: { first_name: "Ana" } }
    follow_redirect!

    expect(request.path).to eq(new_session_path)
    expect(refused?).to be(true)
  end

  it "says so on the page that asks someone to confirm who they are" do
    operator = create(:user, :operator)
    sign_in(operator)
    operator.sessions.update_all(reauthenticated_at: nil)

    post operations_operatorships_path, params: { operatorship: { email_address: "ana@example.com" } }
    follow_redirect!

    expect(request.path).to eq(new_settings_reauthentication_path)
    expect(refused?).to be(true)
  end

  it "says so on the code of conduct someone has to agree to first" do
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(true)
    sign_in(create(:user))

    patch settings_profile_path, params: { user: { first_name: "Ana" } }
    follow_redirect!

    expect(request.path).to eq(code_of_conduct_path)
    expect(refused?).to be(true)
  end

  it "says so when the record was gone" do
    user = create(:user)
    sign_in(user)

    patch workspace_project_path(user.personal_workspace, "gone"), params: { project: { name: "Roadmap" } }
    follow_redirect! while response.redirect?

    expect(refused?).to be(true)
  end

  it "says nothing once a form is accepted, nor on the page after a refusal" do
    user = create(:user)
    project = create(:project, workspace: user.personal_workspace, created_by: user)
    sign_in(user)

    patch workspace_project_path(user.personal_workspace, project), params: { project: { name: "Roadmap" } }
    follow_redirect! while response.redirect?

    expect(project.reload.name).to eq("Roadmap")
    expect(refused?).to be(false)

    patch workspace_project_path(user.personal_workspace, "gone"), params: { project: { name: "Roadmap" } }
    follow_redirect! while response.redirect?
    get edit_workspace_project_path(user.personal_workspace, project)

    expect(response).to have_http_status(:ok)
    expect(refused?).to be(false)
  end
end
