require "rails_helper"

RSpec.describe "Reading the list of policies at boot" do
  def own_file(yaml) = Tempfile.new([ "policies", ".yml" ]).tap { |file| file.write(yaml) }.tap(&:close)

  # Runs the real initializer, whose block runs at once in an app that has already started.
  def boot_with(yaml)
    paths = PolicyDocument::PATHS
    own = own_file(yaml)
    stub_const("PolicyDocument::PATHS", [ Rails.root.join("config/policies.yml"), Pathname(own.path) ])
    load Rails.root.join("config/initializers/policies.rb")
    yield if block_given?
  ensure
    stub_const("PolicyDocument::PATHS", paths)
    PolicyDocument.load_descriptions
  end

  def sections_of_content(words) = "content: { sections: { photos: #{words} } }"

  it "stops the app for a mistake in its own sections, naming the files, the policy and the section" do
    mistake = sections_of_content("{ heading: spec_words.photos, colour: red }")

    expect { boot_with(mistake) }.to raise_error(ArgumentError, %r{config/policies\.yml.*content, photos: colour: "red"})
  end

  it "stops the app for a file that isn't YAML, or holds what YAML shouldn't, naming the file" do
    [ "content: { sections: [", "content: { sections: { photos: 2027-01-01 } }" ].each do |mistake|
      expect { boot_with(mistake) }.to raise_error(ArgumentError, %r{config/policies\.yml})
    end
  end

  it "needs no words, which may be missing until a page is opened" do
    sections = sections_of_content("{ heading: spec_words.nowhere, paragraphs: [spec_words.nowhere_either] }")

    expect { boot_with(sections) }.not_to raise_error
  end

  it "leaves pages to read no file, and to follow a setting that changes later" do
    sections = sections_of_content("{ heading: spec_words.photos, needs: operator_contact, paragraphs: [] }")

    boot_with(sections) do
      allow(YAML).to receive(:safe_load_file).and_call_original

      shown = [ nil, "help@example.com" ].map do |contact|
        allow(Rails.configuration.x.operator).to receive(:contact).and_return(contact)
        PolicyDocument.find("content").sections.map(&:key)
      end

      expect(shown).to eq([ [], %w[photos] ])
      expect(YAML).not_to have_received(:safe_load_file)
    end
  end

  it "reads the files again where code reloads, so an edit shows without a restart" do
    boot_with("") do
      allow(Rails.configuration).to receive(:enable_reloading).and_return(true)
      PolicyDocument::PATHS.last.write(sections_of_content("{ heading: spec_words.photos, paragraphs: [] }"))

      expect(PolicyDocument.find("content").sections.map(&:key)).to eq(%w[photos])
    end
  end
end
