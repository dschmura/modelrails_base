require "rails_helper"

RSpec.describe StoredFile::RehomeJob do
  include ActiveJob::TestHelper
  include StoredFileFixtures

  def bare_blob(filename = "chart.jpg") = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(fixture_bytes("gps.jpg")), filename:, content_type: "image/jpeg")

  # A document whose saved body embeds these blobs after a line of text, as Action Text kept them before stored files.
  def document_embedding(*blobs, project: create(:project))
    nodes = blobs.map { |blob| ActionText::Attachment.from_attachable(blob).to_html }
    create(:resource, project:).resourceable.tap { |document| document.update!(body: "<p>Quarterly notes</p>#{nodes.join}") }
  end

  def named_by(node) = GlobalID::Locator.locate_signed(node["sgid"], for: ActionText::Attachable::LOCATOR_NAME)

  it "turns each bare blob in a document into a stored file the document holds, and rewrites its node to name it" do
    chart = bare_blob("chart.jpg")
    floor_plan = bare_blob("floor-plan.jpg")
    document = document_embedding(chart, floor_plan)

    described_class.perform_now

    stored_files = document.stored_files.order(:id).to_a
    nodes = stored_nodes(document)
    aggregate_failures do
      expect(stored_files.map { |stored_file| stored_file.details["rehomed_from_blob_id"] }).to eq([ chart.id, floor_plan.id ])
      expect(nodes.map { |node| named_by(node) }).to eq(stored_files)
      expect(nodes.map { |node| Document::NODE_ATTRIBUTES_STRIPPED.map { |name| node[name] } }).to all(all(be_nil))
      expect(document.body.to_plain_text).to include("Quarterly notes")
    end
  end
end
