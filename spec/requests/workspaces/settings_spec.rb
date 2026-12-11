require "rails_helper"

RSpec.describe "Workspace Settings", type: :request do
  describe "unauthenticated access" do
    it "redirects GET /workspaces/:slug/settings/edit to sign in" do
      get edit_workspace_settings_path(workspace_slug: "any-slug")
      expect(response).to redirect_to(new_session_path)
    end
  end

  context "authenticated" do
    describe "GET /workspaces/:workspace_slug/settings/edit" do
      it "renders the settings form" do
        workspace = create(:workspace)
        sign_in_as_owner_of(workspace)
        get edit_workspace_settings_path(workspace)
        expect(response).to have_http_status(:ok)
      end
    end

    describe "PATCH /workspaces/:workspace_slug/settings" do
      it "updates max_members" do
        workspace = create(:workspace)
        sign_in_as_owner_of(workspace)
        patch workspace_settings_path(workspace), params: { workspace: { max_members: 10 } }
        expect(workspace.reload.max_members).to eq(10)
      end

      it "updates max_projects" do
        workspace = create(:workspace)
        sign_in_as_owner_of(workspace)
        patch workspace_settings_path(workspace), params: { workspace: { max_projects: 5 } }
        expect(workspace.reload.max_projects).to eq(5)
      end

      it "redirects with success message" do
        workspace = create(:workspace)
        sign_in_as_owner_of(workspace)
        patch workspace_settings_path(workspace), params: { workspace: { max_members: 10 } }
        expect(response).to redirect_to(edit_workspace_settings_path(workspace))
        expect(flash[:notice]).to eq(I18n.t("workspaces.settings.update.success"))
      end
    end

    describe "PATCH file limits" do
      it "stores a size entered in megabytes as bytes" do
        workspace = create(:workspace)
        sign_in_as_owner_of(workspace)
        patch workspace_settings_path(workspace), params: { workspace: { file_limits: { pdf: { size_mb: "20" } } } }
        expect(workspace.reload.file_limits).to eq({ "pdf" => { "size" => 20 * 1024 * 1024 } })
      end

      it "stores a fractional megabyte size as whole bytes" do
        workspace = create(:workspace)
        sign_in_as_owner_of(workspace)
        patch workspace_settings_path(workspace), params: { workspace: { file_limits: { svg: { size_mb: "0.5" } } } }
        expect(workspace.reload.file_limits).to eq({ "svg" => { "size" => 524_288 } })
      end

      it "turns a kind off and back on" do
        workspace = create(:workspace)
        sign_in_as_owner_of(workspace)
        patch workspace_settings_path(workspace), params: { workspace: { file_limits: { svg: { enabled: "0" } } } }
        expect(workspace.reload.file_limits).to eq({ "svg" => { "enabled" => false } })
        patch workspace_settings_path(workspace), params: { workspace: { file_limits: { svg: { enabled: "1" } } } }
        expect(workspace.reload.file_limits).to eq({})
      end

      it "removes a limit whose field is left empty, keeping the limits the form does not carry" do
        workspace = create(:workspace, file_limits: { "pdf" => { "size" => 5.megabytes }, "image" => { "pixels" => 1000 } })
        sign_in_as_owner_of(workspace)
        patch workspace_settings_path(workspace), params: { workspace: { file_limits: { pdf: { size_mb: "" } } } }
        expect(workspace.reload.file_limits).to eq({ "image" => { "pixels" => 1000 } })
      end

      it "refuses a size above the app's limit with the message, keeping what was typed" do
        workspace = create(:workspace)
        sign_in_as_owner_of(workspace)
        patch workspace_settings_path(workspace), params: { workspace: { file_limits: { pdf: { size_mb: "51" } } } }
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.body).to include("PDFs can be at most 50 MB.")
        expect(response.body).to match(/<input[^>]*name="workspace\[file_limits\]\[pdf\]\[size_mb\]"[^>]*value="51"/)
        expect(workspace.reload.file_limits).to eq({})
      end

      it "refuses a size that is not a number" do
        workspace = create(:workspace)
        sign_in_as_owner_of(workspace)
        patch workspace_settings_path(workspace), params: { workspace: { file_limits: { pdf: { size_mb: "lots" } } } }
        expect(response).to have_http_status(:unprocessable_entity)
        expect(workspace.reload.file_limits).to eq({})
      end

      it "refuses a member who may not manage settings, leaving the limits alone" do
        workspace = create(:workspace)
        viewer = create(:user)
        create(:membership, :viewer, user: viewer, workspace: workspace)
        sign_in(viewer)
        patch workspace_settings_path(workspace), params: { workspace: { file_limits: { pdf: { size_mb: "20" } } } }
        expect(response).to redirect_to(workspace_path(workspace))
        expect(workspace.reload.file_limits).to eq({})
      end

      it "shows each kind with the app's limit beside the field" do
        workspace = create(:workspace, file_limits: { "pdf" => { "size" => 5.megabytes } })
        sign_in_as_owner_of(workspace)
        get edit_workspace_settings_path(workspace)
        expect(response.body).to include("up to 50 MB")
        expect(response.body).to match(/name="workspace\[file_limits\]\[pdf\]\[size_mb\]"[^>]*value="5"/)
      end
    end

    describe "PATCH with invalid params" do
      it "returns unprocessable entity for zero max_members" do
        workspace = create(:workspace)
        sign_in_as_owner_of(workspace)
        patch workspace_settings_path(workspace), params: { workspace: { max_members: 0 } }
        expect(response).to have_http_status(:unprocessable_entity)
      end
    end

    describe "authorization" do
      it "rejects non-owner/admin access" do
        workspace = create(:workspace)
        sign_in_as_owner_of(workspace)
        viewer = create(:user)
        create(:membership, :viewer, user: viewer, workspace: workspace)
        sign_in(viewer)
        get edit_workspace_settings_path(workspace)
        expect(response).to redirect_to(workspace_path(workspace))
      end
    end
  end
end
