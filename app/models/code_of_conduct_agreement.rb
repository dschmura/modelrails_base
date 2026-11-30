class CodeOfConductAgreement
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :agreed, :string
  attribute :version, :string, default: -> { CodeOfConduct::VERSION }

  validates :agreed, acceptance: { accept: "1", allow_nil: false }

  def current_version?
    version == CodeOfConduct::VERSION
  end
end
