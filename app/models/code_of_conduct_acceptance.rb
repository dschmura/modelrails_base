class CodeOfConductAcceptance < ApplicationRecord
  belongs_to :user

  validates :version, presence: true
end
