require "rails_helper"

RSpec.describe Document do
  include ActiveJob::TestHelper
  include StoredFileFixtures

  def document_in(project) = create(:resource, project:).resourceable

  def waiting_upload(uploader:, workspace:)
    stored_file = create(:stored_file, uploader:, workspace:)
    stored_file.upload.attach(io: StringIO.new(fixture_bytes("gps.jpg")), filename: "upload", content_type: "image/jpeg")
    stored_file
  end

  # The node as Lexxy posts it, with the editor's own url, filename and size.
  def figure(sgid, alt: "A bar chart", caption: "Sales by quarter")
    %(<action-text-attachment sgid="#{sgid}" content-type="image/jpeg" url="/files/preview" filename="chart.jpg" filesize="2048" alt="#{alt}" caption="#{caption}"></action-text-attachment>)
  end

  def stored_nodes(document) = document.reload.body.body.fragment.find_all("action-text-attachment")

  describe "#write" do
    it "claims the writer's own unclaimed file" do
      project = create(:project)
      document = document_in(project)
      upload = waiting_upload(uploader: project.created_by, workspace: project.workspace)

      document.write(figure(upload.attachable_sgid), by: project.created_by, workspace: project.workspace)

      expect(upload.reload).to have_attributes(holder: document, state: "processing")
      expect(StoredFile::ProcessJob).to have_been_enqueued.with(upload, upload.revision)
    end

    it "stores a claimed node without its url, filename or filesize, keeping its alt text and caption" do
      project = create(:project)
      document = document_in(project)
      upload = waiting_upload(uploader: project.created_by, workspace: project.workspace)

      document.write(figure(upload.attachable_sgid), by: project.created_by, workspace: project.workspace)

      expect(stored_nodes(document).sole.to_h).to eq(
        "sgid" => upload.attachable_sgid, "content-type" => "image/jpeg", "alt" => "A bar chart", "caption" => "Sales by quarter"
      )
    end

    it "claims for a document this write saves for the first time" do
      project = create(:project)
      document = Document.new
      upload = waiting_upload(uploader: project.created_by, workspace: project.workspace)

      document.write(figure(upload.attachable_sgid), by: project.created_by, workspace: project.workspace)

      expect(document).to be_persisted
      expect(upload.reload.holder).to eq(document)
    end

    it "keeps a file this document already holds, without claiming it again" do
      project = create(:project)
      document = document_in(project)
      held = ready_stored_file(uploader: project.created_by, workspace: project.workspace, holder: document)

      document.write(figure(held.attachable_sgid), by: project.created_by, workspace: project.workspace)

      expect(document.stored_files).to eq([ held ])
      expect(held.reload).to have_attributes(holder: document, state: "ready")
      expect(StoredFile::ProcessJob).not_to have_been_enqueued
      expect(stored_nodes(document).sole["sgid"]).to eq(held.attachable_sgid)
    end

    it "copies a file another document holds when the writer may see it, and the node names the copy" do
      project = create(:project)
      document = document_in(project)
      source = ready_stored_file(uploader: create(:user), workspace: project.workspace, holder: document_in(project))

      document.write(figure(source.attachable_sgid), by: project.created_by, workspace: project.workspace)

      copy = document.stored_files.sole
      expect(copy.id).not_to eq(source.id)
      expect(copy).to have_attributes(uploader: source.uploader, workspace: project.workspace, state: "processing")
      expect(source.reload.holder).not_to eq(document)
      expect(stored_nodes(document).sole.to_h).to eq(
        "sgid" => copy.attachable_sgid, "content-type" => "image/jpeg", "alt" => "A bar chart", "caption" => "Sales by quarter"
      )
    end
  end
end
