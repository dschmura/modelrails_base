require "rails_helper"

RSpec.describe StoredFile do
  # A document others can reach: its project's creator, another project member and a client, as a document's file allows.
  def shared_document_figure
    project = create(:project, clientside_enabled: true)
    resource = create(:resource, project:, status: "published", shared_with_client: true)
    member = add_member(project.workspace).user
    create(:project_membership, project:, user: member)
    client = create(:client_access, project:).user
    figure = create(:stored_file, uploader: nil, holder: resource.resourceable, workspace: project.workspace, state: "processing")
    [ figure, { creator: resource.created_by, member:, client:, nobody: nil } ]
  end

  describe "with no uploader" do
    it "is saved, with nothing recorded as its uploader" do
      figure, = shared_document_figure

      expect(figure.reload.uploader).to be_nil
    end
  end
end
