module Operations
  class PoliciesController < BaseController
    def index
      authorize [ :operations, PolicyVersion ]
      @versions = PolicyDocument.all.index_with { |document| PolicyVersion.current(document.key) }
    end
  end
end
