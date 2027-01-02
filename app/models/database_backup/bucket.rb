# frozen_string_literal: true

class DatabaseBackup
  class Bucket
    # What the bucket's own rule was set to, as the operator told the app. Nil when they didn't.
    attr_reader :retention

    def initialize(service = nil, retention: nil)
      @service = service
      @retention = retention
    end

    delegate :upload, :download, to: :service

    def prune(_prefix, keep:)
      # The bucket's lifecycle rule prunes, so the server's key needs no delete permission.
    end

    def caveat = nil

    private
      def service = @service ||= ActiveStorage::Blob.services.fetch(:object_storage)
  end
end
