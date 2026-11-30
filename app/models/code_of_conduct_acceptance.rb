class CodeOfConductAcceptance < ApplicationRecord
  belongs_to :user
  belongs_to :workspace, optional: true

  attribute :version, :string, default: -> { CodeOfConduct::VERSION }
  validates :version, presence: true
end
