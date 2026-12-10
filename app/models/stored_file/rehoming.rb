class StoredFile < ApplicationRecord
  # A rich text's bare blob from before stored files, taken onto a stored file its document holds. See /docs/developer/stored-files.
  module Rehoming
    extend ActiveSupport::Concern

    class NotRehomable < StandardError; end

    # What the document upload route takes. Any other blob, an SVG included, is left a bare blob, as before.
    KINDS = ApplicationRecord::IMAGE_CONTENT_TYPES.index_with("image").merge("application/pdf" => "pdf").freeze

    class_methods do
      # One stored file per blob and holder, so the job and a save posting the old node again never make a second.
      # Called inside the transaction that rewrites the node, whose immediate SQLite lock keeps two callers from racing.
      def rehome_blob!(blob, holder:)
        raise NotRehomable, "only a document is re-homed onto, not a #{holder.class.name}" unless holder.is_a?(Document)
        raise NotRehomable, "blob #{blob.id} is #{blob.content_type}, neither an image nor a PDF" unless KINDS.key?(blob.content_type)

        rehomed_from(blob, holder) || rehome(blob, holder)
      end

      # The blob a rich-text node names, by its sgid first, else by any Active Storage address its url reaches.
      def legacy_blob(node)
        named = attachable_named(node["sgid"])
        return named if named.is_a?(ActiveStorage::Blob)

        blob_addressed(node["url"]) unless named
      end

      # Document bodies whose embeds, which Action Text resets from the body on each save, still hold a blob this re-homes.
      def legacy_bodies
        embedding = ActiveStorage::Attachment.joins(:blob).where(record_type: ActionText::RichText.polymorphic_name, name: "embeds")
                                             .where(active_storage_blobs: { content_type: KINDS.keys })
        ActionText::RichText.where(record_type: Document.polymorphic_name, name: "body", id: embedding.select(:record_id))
      end

      def legacy_rows_remaining = legacy_bodies.count

      private

      def attachable_named(sgid)
        GlobalID::Locator.locate_signed(sgid, for: ActionText::Attachable::LOCATOR_NAME) if sgid.present?
      rescue ActiveRecord::RecordNotFound
        nil
      end

      # Whichever Active Storage route the address reaches once a browser resolves it, so no spelling of it is a remote image.
      def blob_addressed(url)
        route = Rails.application.routes.recognize_path(browser_path(url.to_s))
        signed_id = route[:signed_id] || route[:signed_blob_id]
        ActiveStorage::Blob.find_signed(signed_id) if route[:controller].to_s.start_with?("active_storage/") && signed_id
      rescue ActionController::RoutingError, ActionController::BadRequest, URI::Error, ArgumentError
        nil
      end

      # The path as a browser requests it: tabs and newlines gone, backslashes as slashes, unsafe characters escaped,
      # and dot segments (encoded too) resolved.
      def browser_path(url)
        url = url.strip.delete("\t\n\r").tr("\\", "/").gsub(/[^!-~]|["<>`{}|^\[\]]/) { |character| ERB::Util.url_encode(character) }
        path = url.split(/[?#]/, 2).first.to_s.sub(%r{\A[a-z][a-z\d+.-]*:}i, "").sub(%r{\A//[^/]*}, "")
        path.split("/", -1).each_with_object([]) do |segment, kept|
          case segment.gsub(/%2e/i, ".")
          when "." then next
          when ".." then kept.pop
          else kept << segment
          end
        end.join("/").prepend("/")
      end

      # The blob's id sits in the file's details beside its name: no column to migrate, and never a detail anyone is shown.
      def rehomed_from(blob, holder) = where(holder:).find { |stored_file| stored_file.details.to_h["rehomed_from_blob_id"] == blob.id }

      # Nobody is known to have uploaded the blob, so the file has no uploader and its original goes to nobody.
      def rehome(blob, holder)
        workspace = holder.resource&.project&.workspace or raise NotRehomable, "document #{holder.id} has no workspace"
        raise NotRehomable, "blob #{blob.id} is not embedded by this document, or is attached outside its workspace's document bodies" unless embedded_here?(blob, holder, workspace)

        stored_file = create!(uploader: nil, workspace:, holder:, kind: KINDS[blob.content_type], state: "processing",
                              details: { "filename" => blob.filename.to_s, "rehomed_from_blob_id" => blob.id },
                              upload: { io: StringIO.new(blob.download), filename: "upload", content_type: blob.content_type })
        ProcessJob.perform_later(stored_file, stored_file.revision)
        stored_file
      end

      # A posted sgid can name any blob: the holder's saved body must embed it, and nothing but this workspace's documents'
      # rich text may attach it. A copy anywhere else fails closed, since no surviving row says which workspace uploaded it.
      def embedded_here?(blob, holder, workspace)
        attachments = ActiveStorage::Attachment.where(blob_id: blob.id)
        documents = Document.joins(resource: :project).where(projects: { workspace_id: workspace.id })
        bodies = ActionText::RichText.where(record_type: Document.polymorphic_name, record_id: documents.select(:id))
        attachments.exists?(record: holder.body, name: "embeds") &&
          attachments.where.not(record_type: ActionText::RichText.polymorphic_name, name: "embeds", record_id: bodies.select(:id)).none?
      end
    end
  end
end
