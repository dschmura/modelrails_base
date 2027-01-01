# An app can list sections of its own, so examples ask for these instead of naming one.
module PolicySectionHelpers
  def described_sections = PolicyDocument.find("code_of_conduct").sections

  def first_section = described_sections.first

  def second_section = described_sections.second

  # As if an update changed the standard wording of a section.
  def reword(section, words)
    keys = section.parts.except("heading").values.flatten
    allow(I18n).to receive(:t!).and_call_original
    allow(I18n).to receive(:t!).with(keys.first, any_args).and_return(words)
  end
end

RSpec.configure do |config|
  %i[request system view].each { |type| config.include PolicySectionHelpers, type: type }
end
