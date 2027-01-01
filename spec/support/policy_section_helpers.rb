# An app can list sections of its own, so examples ask for these instead of naming one.
module PolicySectionHelpers
  def described_sections = PolicyDocument.find("code_of_conduct").sections

  def first_section = described_sections.first

  def second_section = described_sections.second
end

RSpec.configure do |config|
  %i[request system view].each { |type| config.include PolicySectionHelpers, type: type }
end
