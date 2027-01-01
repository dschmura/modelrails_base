module Operations
  class PoliciesController < BaseController
    def index
      authorize [ :operations, PolicyVersion ]
      @versions = PolicyDocument.all.index_with { |document| PolicyVersion.current_without_words(document.key) }
    end
  end
end
