require "rails_helper"

RSpec.describe WritesRichTextFiles do
  include StoredFileFixtures

  # A holder whose rich text is not called body, over the documents table so no migration is needed.
  def define_memo
    stub_const("Memo", Class.new(ApplicationRecord) do
      self.table_name = "documents"
      include HoldsFiles
      include WritesRichTextFiles

      has_rich_text :notes
      writes_rich_text_files :notes
    end)
  end

  def node_naming(stored_file) = %(<action-text-attachment sgid="#{stored_file.attachable_sgid}" content-type="image/jpeg" url="/files/preview" filename="chart.jpg" filesize="2048" alt="A chart"></action-text-attachment>)

  it "claims the writer's upload into the field its holder names, and keeps it on the next save" do
    memo = define_memo.create!
    project = create(:project)
    upload = create(:stored_file, uploader: project.created_by, workspace: project.workspace)
    upload.upload.attach(io: StringIO.new(fixture_bytes("gps.jpg")), filename: "upload", content_type: "image/jpeg")
    html = "<p>Agenda</p>#{node_naming(upload)}"

    memo.write(html, by: project.created_by, workspace: project.workspace)
    written = memo.reload.write(html, by: project.created_by, workspace: project.workspace)

    expect(written.errors).to be_empty
    expect(upload.reload).to have_attributes(holder: memo, state: "processing")
    expect(memo.reload.notes.body.fragment.find_all("action-text-attachment").sole.to_h).to eq(
      "sgid" => upload.attachable_sgid, "content-type" => "image/jpeg", "alt" => "A chart"
    )
  end

  it "refuses on the field its holder names" do
    memo = define_memo.create!
    project = create(:project)
    elsewhere = ready_stored_file(workspace: create(:workspace), holder: create(:resource).resourceable)

    memo.write(node_naming(elsewhere), by: project.created_by, workspace: project.workspace)

    expect(memo.errors.details).to eq(notes: [ { error: :file_from_another_workspace } ])
  end

  it "copies a file another holder's rich text holds, when the writer may see it" do
    project = create(:project)
    source = ready_stored_file(uploader: project.created_by, workspace: project.workspace, holder: define_memo.create!)
    document = create(:resource, project:).resourceable

    written = document.write(node_naming(source), by: project.created_by, workspace: project.workspace)

    expect(written.errors).to be_empty
    expect(document.stored_files.sole).to have_attributes(uploader: project.created_by, state: "processing")
    expect(document.stored_files.sole.id).not_to eq(source.id)
  end

  it "refuses a user's avatar original even to that user, since no rich text holds it" do
    project = create(:project)
    user = project.created_by
    avatar = ready_stored_file(uploader: user, workspace: project.workspace, holder: user)
    document = create(:resource, project:).resourceable

    document.write(node_naming(avatar), by: user, workspace: project.workspace)

    expect(document.errors.details[:body]).to eq([ { error: :file_not_visible } ])
    expect(document.stored_files).to be_empty
  end
end
