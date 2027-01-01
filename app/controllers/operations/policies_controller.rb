module Operations
  class PoliciesController < BaseController
    def index
      authorize [ :operations, PolicyVersion ]
      @versions = PolicyDocument.all.index_with { |document| current_without_words(document) }
    end

    private

    def current_without_words(document)
      PolicyVersion.select(PolicyVersion.column_names - %w[sections]).current(document.key)
    end
  end
end
