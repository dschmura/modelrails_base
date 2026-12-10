require "rails_helper"

RSpec.describe Document do
  include ActiveJob::TestHelper
  include StoredFileFixtures
  include QpdfHelpers

  def document_in(project) = create(:resource, project:).resourceable

  def waiting_upload(uploader:, workspace:)
    stored_file = create(:stored_file, uploader:, workspace:)
    stored_file.upload.attach(io: StringIO.new(fixture_bytes("gps.jpg")), filename: "upload", content_type: "image/jpeg")
    stored_file
  end

  # The node as Lexxy posts it, with the editor's own url, filename, size and dimensions.
  def figure(sgid, alt: "A bar chart", caption: "Sales by quarter")
    %(<action-text-attachment sgid="#{sgid}" content-type="image/jpeg" url="/files/preview" filename="chart.jpg" filesize="2048" width="800" height="600" alt="#{alt}" caption="#{caption}"></action-text-attachment>)
  end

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
        "sgid" => upload.attachable_sgid, "content-type" => "image/jpeg", "width" => "800", "height" => "600", "alt" => "A bar chart", "caption" => "Sales by quarter"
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
        "sgid" => copy.attachable_sgid, "content-type" => "image/jpeg", "width" => "800", "height" => "600", "alt" => "A bar chart", "caption" => "Sales by quarter"
      )
    end

    it "drops another writer's unclaimed file, saving the rest without its node" do
      project = create(:project)
      document = document_in(project)
      theirs = waiting_upload(uploader: create(:user), workspace: project.workspace)

      document.write("<p>Our results</p>#{figure(theirs.attachable_sgid)}", by: project.created_by, workspace: project.workspace)

      expect(stored_nodes(document)).to be_empty
      expect(document.body.to_plain_text).to eq("Our results")
      expect(theirs.reload).to have_attributes(holder: nil, state: "waiting")
    end

    it "claims the writer's own waiting PDF as it claims an image, storing its node without url, filename or filesize" do
      project = create(:project)
      document = document_in(project)
      upload = create(:stored_file, kind: "pdf", uploader: project.created_by, workspace: project.workspace)
      upload.upload.attach(io: StringIO.new("%PDF-1.7\n"), filename: "upload", content_type: "application/pdf")
      node = %(<action-text-attachment sgid="#{upload.attachable_sgid}" content-type="application/pdf" url="/files/preview" filename="minutes.pdf" filesize="2048" caption="Minutes"></action-text-attachment>)

      document.write(node, by: project.created_by, workspace: project.workspace)

      expect(upload.reload).to have_attributes(holder: document, state: "processing")
      expect(StoredFile::ProcessJob).to have_been_enqueued.with(upload, upload.revision)
      expect(stored_nodes(document).sole.to_h).to eq("sgid" => upload.attachable_sgid, "content-type" => "application/pdf", "caption" => "Minutes")
    end

    it "copies a ready PDF another document holds, as it copies an image" do
      project = create(:project)
      document = document_in(project)
      source = create(:stored_file, kind: "pdf", workspace: project.workspace, holder: document_in(project))
      source.upload.attach(io: StringIO.new(sample_pdf), filename: "upload", content_type: "application/pdf")
      source.process(source.begin_processing!)
      node = %(<action-text-attachment sgid="#{source.attachable_sgid}" content-type="application/pdf"></action-text-attachment>)

      document.write(node, by: project.created_by, workspace: project.workspace)

      copy = document.stored_files.sole
      expect(copy).to have_attributes(kind: "pdf", state: "processing", original_content_type: "application/pdf")
      expect(stored_nodes(document).sole["sgid"]).to eq(copy.attachable_sgid)
    end

    it "leaves legacy image and PDF blob nodes exactly as they are" do
      project = create(:project)
      document = document_in(project)
      image = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(fixture_bytes("gps.jpg")), filename: "chart.jpg", content_type: "image/jpeg")
      pdf = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("%PDF-1.4"), filename: "report.pdf", content_type: "application/pdf")
      nodes = [ image, pdf ].map { |blob| ActionText::Attachment.from_attachable(blob, caption: "From before", url: "/legacy", filename: blob.filename.to_s) }

      document.write(nodes.map(&:to_html).join, by: project.created_by, workspace: project.workspace)

      expect(stored_nodes(document).map(&:to_h)).to eq(nodes.map { |node| node.node.to_h })
    end

    it "claims, copies and releases nothing, and enqueues no job, when a copy fails part way through the write" do
      project = create(:project)
      document = document_in(project)
      gone = ready_stored_file(uploader: project.created_by, workspace: project.workspace, holder: document)
      upload = waiting_upload(uploader: project.created_by, workspace: project.workspace)
      copyable = ready_stored_file(workspace: project.workspace, holder: document_in(project))
      unopenable = ready_stored_file(workspace: project.workspace, holder: document_in(project))
      unopenable.original.attach(io: StringIO.new(StoredFile::Original.encrypt("bytes", stored_file_id: unopenable.id + 1)), **StoredFile::Original::STORED_AS)
      html = [ upload, copyable, unopenable ].map { |stored_file| figure(stored_file.attachable_sgid) }.join
      clear_enqueued_jobs

      document.write(html, by: project.created_by, workspace: project.workspace)

      expect(document.errors.details[:body]).to include({ error: :file_not_ready })
      expect(upload.reload).to have_attributes(holder: nil, state: "waiting")
      expect(document.stored_files.reload).to eq([ gone ])
      expect(document.reload.body.to_plain_text).to eq("Default content")
      expect(StoredFile::ProcessJob).not_to have_been_enqueued
      expect(ActiveStorage::PurgeJob).not_to have_been_enqueued
    end

    it "reads no file's bytes to claim or keep" do
      project = create(:project)
      document = document_in(project)
      held = ready_stored_file(uploader: project.created_by, workspace: project.workspace, holder: document)
      upload = waiting_upload(uploader: project.created_by, workspace: project.workspace)
      allow(ActiveStorage::Blob.service).to receive(:download).and_call_original
      allow(ActiveStorage::Blob.service).to receive(:download_chunk).and_call_original

      document.write(figure(held.attachable_sgid) + figure(upload.attachable_sgid), by: project.created_by, workspace: project.workspace)

      expect(ActiveStorage::Blob.service).not_to have_received(:download)
      expect(ActiveStorage::Blob.service).not_to have_received(:download_chunk)
    end

    describe "releasing" do
      it "releases a file this document held that no node names any more" do
        project = create(:project)
        document = document_in(project)
        kept = ready_stored_file(uploader: project.created_by, workspace: project.workspace, holder: document)
        gone = ready_stored_file(uploader: project.created_by, workspace: project.workspace, holder: document)

        document.write(figure(kept.attachable_sgid), by: project.created_by, workspace: project.workspace)

        expect(StoredFile).not_to exist(gone.id)
        expect(document.stored_files).to eq([ kept ])
      end

      it "keeps a file while any node still names it, when one of two nodes naming it goes" do
        project = create(:project)
        document = document_in(project)
        twice = ready_stored_file(uploader: project.created_by, workspace: project.workspace, holder: document)
        document.update!(body: figure(twice.attachable_sgid) + figure(twice.attachable_sgid))

        document.write(figure(twice.attachable_sgid), by: project.created_by, workspace: project.workspace)

        expect(twice.reload.holder).to eq(document)
      end

      it "releases its own copy and leaves the file another document holds untouched" do
        project = create(:project)
        document = document_in(project)
        other = document_in(project)
        source = ready_stored_file(workspace: project.workspace, holder: other)
        copy = source.copy_for(holder: document, workspace: project.workspace)

        document.write("<p>No figure</p>", by: project.created_by, workspace: project.workspace)

        expect(StoredFile).not_to exist(copy.id)
        expect(source.reload).to have_attributes(holder: other, state: "ready")
      end
    end

    it "drops a node naming a stored file that no longer exists" do
      project = create(:project)
      document = document_in(project)
      released = waiting_upload(uploader: project.created_by, workspace: project.workspace)
      released.release!

      document.write("<p>Our results</p>#{figure(released.attachable_sgid)}", by: project.created_by, workspace: project.workspace)

      expect(stored_nodes(document)).to be_empty
      expect(document.body.to_plain_text).to eq("Our results")
    end

    describe "refusing" do
      def body_message(key) = I18n.t("activerecord.errors.models.document.attributes.body.#{key}")

      it "refuses a file from another workspace, saving, claiming and copying nothing" do
        project = create(:project)
        document = document_in(project)
        upload = waiting_upload(uploader: project.created_by, workspace: project.workspace)
        elsewhere = ready_stored_file(uploader: project.created_by, workspace: create(:workspace), holder: create(:document))

        document.write(figure(upload.attachable_sgid) + figure(elsewhere.attachable_sgid), by: project.created_by, workspace: project.workspace)

        expect(document.errors.details[:body]).to include({ error: :file_from_another_workspace })
        expect(document.errors.messages_for(:body)).to eq([ body_message(:file_from_another_workspace) ])
        expect(document.reload.body.to_plain_text).to eq("Default content")
        expect(upload.reload).to have_attributes(holder: nil, state: "waiting")
        expect(document.stored_files).to be_empty
        expect(StoredFile::ProcessJob).not_to have_been_enqueued
      end

      it "refuses a file the writer may not see, saving, claiming and copying nothing" do
        project = create(:project)
        document = document_in(project)
        upload = waiting_upload(uploader: project.created_by, workspace: project.workspace)
        unseen = ready_stored_file(workspace: project.workspace, holder: document_in(create(:project, workspace: project.workspace)))

        document.write(figure(upload.attachable_sgid) + figure(unseen.attachable_sgid), by: project.created_by, workspace: project.workspace)

        expect(document.errors.details[:body]).to include({ error: :file_not_visible })
        expect(document.errors.messages_for(:body)).to eq([ body_message(:file_not_visible) ])
        expect(document.reload.body.to_plain_text).to eq("Default content")
        expect(upload.reload).to have_attributes(holder: nil, state: "waiting")
        expect(document.stored_files).to be_empty
        expect(StoredFile::ProcessJob).not_to have_been_enqueued
      end

      it "refuses an upload another save claims first, claiming, copying and releasing nothing" do
        project = create(:project)
        document = document_in(project)
        rival = document_in(project)
        gone = ready_stored_file(uploader: project.created_by, workspace: project.workspace, holder: document)
        upload = waiting_upload(uploader: project.created_by, workspace: project.workspace)
        clear_enqueued_jobs
        raced = false
        allow(StoredFile).to receive(:where).and_wrap_original do |where, *args, **options|
          where.call(*args, **options).load.tap do
            upload.update_columns(holder_type: "Document", holder_id: rival.id, state: "processing") unless raced
            raced = true
          end
        end

        document.write(figure(upload.attachable_sgid), by: project.created_by, workspace: project.workspace)

        expect(document.errors.details[:body]).to include({ error: :file_changed })
        expect(document.errors.messages_for(:body)).to eq([ body_message(:file_changed) ])
        expect(document.reload.body.to_plain_text).to eq("Default content")
        expect(upload.reload.holder).to eq(rival)
        expect(document.stored_files).to eq([ gone ])
        expect(StoredFile::ProcessJob).not_to have_been_enqueued
      end

      it "refuses a file held by anything but a document, such as the workspace's logo, copying nothing" do
        project = create(:project)
        document = document_in(project)
        logo = ready_stored_file(workspace: project.workspace, holder: project.workspace)

        document.write(figure(logo.attachable_sgid), by: project.created_by, workspace: project.workspace)

        expect(document.errors.details[:body]).to include({ error: :file_not_visible })
        expect(document.reload.body.to_plain_text).to eq("Default content")
        expect(document.stored_files).to be_empty
        expect(StoredFile::ProcessJob).not_to have_been_enqueued
      end

      it "refuses a file another document holds that is not ready to copy, saving and copying nothing" do
        project = create(:project)
        document = document_in(project)
        processing = ready_stored_file(workspace: project.workspace, holder: document_in(project))
        processing.update_column(:state, "processing")

        document.write(figure(processing.attachable_sgid), by: project.created_by, workspace: project.workspace)

        expect(document.errors.details[:body]).to include({ error: :file_not_ready })
        expect(document.errors.messages_for(:body)).to eq([ body_message(:file_not_ready) ])
        expect(document.reload.body.to_plain_text).to eq("Default content")
        expect(document.stored_files).to be_empty
        expect(StoredFile::ProcessJob).not_to have_been_enqueued
      end
    end
  end
end
