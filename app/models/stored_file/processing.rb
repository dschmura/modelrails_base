class StoredFile < ApplicationRecord
  # A stored file's way from upload to ready. See /docs/developer/stored-files.
  module Processing
    extend ActiveSupport::Concern

    # The lowest of the kind's ceiling in config/stored_files.yml and the holder's own limit.
    def limit_for(key)
      [ StoredFiles.config[kind.to_sym][key], holder&.stored_file_limits&.dig(kind.to_sym, key) ].compact.min
    end
  end
end
