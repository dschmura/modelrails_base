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

  it "re-homes and rewrites in one transaction, so a raise after re-homing leaves neither the stored file nor the new node" do
    chart = bare_blob
    document = document_embedding(chart)
    allow(Rails.error).to receive(:report)
    allow(StoredFile).to receive(:rehome_blob!).and_wrap_original { |rehome, *args, **options| rehome.call(*args, **options) && raise("after re-homing") }

    described_class.perform_now

    aggregate_failures do
      expect(StoredFile.count).to eq(0)
      expect(stored_nodes(document).map { |node| named_by(node) }).to eq([ chart ])
      expect(StoredFile.legacy_rows_remaining).to eq(1)
    end
  end

  it "reports a document that fails and goes on to re-home the next" do
    failing = document_embedding(bare_blob("failing.jpg"))
    next_one = document_embedding(bare_blob("next.jpg"))
    allow(Rails.error).to receive(:report)
    allow(StoredFile).to receive(:rehome_blob!).and_wrap_original do |rehome, blob, **options|
      blob.filename.to_s == "failing.jpg" ? raise(ActiveRecord::RecordInvalid) : rehome.call(blob, **options)
    end

    described_class.perform_now

    aggregate_failures do
      expect(Rails.error).to have_received(:report).with(ActiveRecord::RecordInvalid, hash_including(context: { document_id: failing.id }))
      expect(failing.stored_files).to be_empty
      expect(next_one.stored_files.count).to eq(1)
    end
  end

  it "leaves a blob it may not re-home as it was, still counted, and re-homes the rest of that document" do
    pasted = bare_blob("pasted.jpg")
    own = bare_blob("own.jpg")
    document = document_embedding(pasted, own)
    document_embedding(pasted)

    described_class.perform_now

    aggregate_failures do
      expect(stored_nodes(document).map { |node| named_by(node) }).to eq([ pasted, document.stored_files.sole ])
      expect(document.stored_files.sole.details["rehomed_from_blob_id"]).to eq(own.id)
      expect(StoredFile.legacy_rows_remaining).to eq(2)
    end
  end
end
