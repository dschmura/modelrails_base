require "rails_helper"

RSpec.describe "The content policy's words", type: :model do
  # The template's own list, whatever an app replaces it with.
  def document = PolicyDocument.find("content", paths: [ Rails.root.join("config/policies.yml") ])

  def set_contact(contact) = allow(Rails.configuration.x.operator).to receive(:contact).and_return(contact)

  def words(key, **values) = I18n.t("content_policy.#{key}", **values)

  def section(key) = document.sections.find { it.key == key }

  # What people read for each wording of a section, by the wording's key.
  def read_in(key)
    section(key).choices.to_h { |choice| [ choice, PolicyText.new(section(key).source(choice)).to_text ] }
  end

  it "come in order, each section under its heading" do
    set_contact("help@example.com")

    sections = document.sections

    keys = %w[ownership use members leaving training age reporting]
    expect(sections.map(&:key)).to eq(keys)
    expect(sections.map(&:heading)).to eq(keys.map { words("#{it}.heading") })
    expect(document.title).to eq(words("title"))
  end

  it "say who owns what people post" do
    expect(read_in("ownership")).to eq("standard" => words("ownership.body"))
  end

  {
    "use" => %w[app_only ask], "members" => %w[look inside free], "training" => %w[never if_agreed], "age" => %w[thirteen sixteen eighteen]
  }.each do |key, choices|
    it "offer the wordings of “#{key}” in order, each with its label and its own words filled in" do
      app_name = I18n.t("application.name")

      offered = section(key)

      expect(offered.choices).to eq(choices)
      expect(choices.map { offered.label(it) }).to eq(choices.map { words("#{key}.#{it}.label") })
      expect(read_in(key)).to eq(choices.index_with { words("#{key}.#{it}.body", app_name: app_name) })
    end
  end

  it "have the first wording picked to start with, except how old people have to be" do
    several = document.sections.select { it.choices.many? }

    expect(several.to_h { [ it.key, it.starting_choice ] }).to eq("use" => "app_only", "members" => "look", "training" => "never", "age" => nil)
  end

  it "say whom to write to where there is a contact" do
    set_contact("help@example.com")

    expect(read_in("leaving")).to eq("standard" => "#{words("leaving.stays")} #{words("leaving.delete_or_write", contact: "help@example.com")}")
    expect(read_in("reporting")).to eq("standard" => words("reporting.body", contact: "help@example.com"))
    expect(section("leaving").source).to include("{operator_contact}")
  end

  it "name nobody to write to without one, and leave out how to report a problem" do
    set_contact(nil)

    expect(read_in("leaving")).to eq("standard" => "#{words("leaving.stays")} #{words("leaving.delete")}")
    expect(document.sections.map(&:key)).to include("leaving")
    expect(document.sections.map(&:key)).not_to include("reporting")
  end

  it "tell operators what each section needs of them" do
    notes = [ "help@example.com", nil ].map do |contact|
      set_contact(contact)
      document.sections.to_h { [ it.key, it.note ] }.compact
    end

    expect(notes).to eq([
      { "age" => words("age.note"), "reporting" => words("reporting.note") },
      { "leaving" => words("leaving.no_contact"), "age" => words("age.note") }
    ])
  end

  it "are seen by nobody until a version is published, and can ask people to agree" do
    version = create(:policy_version, policy: "content")

    expect([ nil, document.standard_version, version ].map { document.visible?(it) }).to eq([ false, false, true ])
    expect(document.asks_for_agreement?).to be(true)
  end

  it "mark no single section as a promise, since all of it waits for publishing" do
    set_contact("help@example.com")

    expect(document.sections).to be_present
    expect(document.sections.select(&:promise?)).to be_empty
  end

  it "are all in the policy", :template_only do
    keys_in = ->(texts, path) { texts.flat_map { |key, text| text.is_a?(Hash) ? keys_in.(text, "#{path}.#{key}") : "#{path}.#{key}" } }

    named = Rails.root.join("config/policies.yml").read.scan(/\bcontent_policy\.[\w.]+/) - [ "content_policy.title" ]

    expect(named).to match_array(keys_in.(I18n.t!("content_policy").except(:title), "content_policy"))
  end

  it "follow an app that calls its workspaces something else", :template_only do
    override = Tempfile.new([ "vocabulary", ".yml" ]).tap { it.write("workspace: { singular: course, plural: courses }") }.tap(&:close)
    Vocabulary.reload!(override: Pathname(override.path))

    said = document.sections.flat_map { read_in(it.key).values }.join(" ")

    expect(said).to include("inside the same course", "stays in its course").and(satisfy { !it.match?(/workspace/i) })
  ensure
    Vocabulary.reload!
  end
end
