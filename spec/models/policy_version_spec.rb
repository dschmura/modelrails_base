require "rails_helper"

RSpec.describe PolicyVersion do
  def section(key, heading: key.titleize, html: "<p>#{key}</p>", included: true)
    { "key" => key, "heading" => heading, "choice" => "standard", "included" => included, "source" => html, "html" => html }
  end

  def version_with(number, *sections) = create(:policy_version, number: number, sections: sections)

  def statements_on_versions
    statements = []
    record = ->(*, payload) { statements << payload[:sql] if payload[:name] != "SCHEMA" && payload[:sql].include?("policy_versions") }
    ActiveSupport::Notifications.subscribed(record, "sql.active_record") { yield }
    statements
  end

  def written_section(key, source, choice: "own", shown: true)
    Struct.new(:key, :heading, :source, :choice, :shown?).new(key, key.titleize, source, choice, shown)
  end

  it "can't be changed or deleted once it is published" do
    version = create(:policy_version)

    expect { version.update!(note: "Changed") }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { version.destroy! }.to raise_error(ActiveRecord::ReadOnlyRecord)
  end

  it "can't be removed with delete, which Rails lets past readonly?" do
    version = create(:policy_version)

    expect { version.delete }.to raise_error(ActiveRecord::ReadOnlyRecord)
  end

  it "can't have a counter raised with increment!" do
    version = create(:policy_version)

    expect { version.increment!(:number) }.to raise_error(ActiveRecord::ReadOnlyRecord)
  end

  it "can't have a counter lowered with decrement!" do
    version = create(:policy_version)

    expect { version.decrement!(:number) }.to raise_error(ActiveRecord::ReadOnlyRecord)
  end

  it "still says who published it after that person is gone" do
    publisher = create(:user, first_name: "Ana", last_name: "Ruiz")
    version = create(:policy_version, publisher: publisher)

    publisher.destroy!

    expect(version.reload).to have_attributes(publisher: nil, publisher_name: "Ana Ruiz")
  end

  it "stores the publisher's name as ciphertext" do
    publisher = create(:user, first_name: "Ana", last_name: "Ruiz")

    version = create(:policy_version, publisher: publisher)

    expect(version.ciphertext_for(:publisher_name)).not_to include("Ana")
  end

  it "can't share a number with another version of the same policy, at the database" do
    create(:policy_version, number: 1)

    twin = build(:policy_version, number: 1)

    expect { twin.save! }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "describes the policy it is a version of, and is addressed by its number" do
    version = create(:policy_version, number: 3)

    expect([ version.document.key, version.to_param ]).to eq([ "code_of_conduct", "3" ])
  end

  it "takes the highest number of that policy as the current one" do
    create(:policy_version, number: 2)
    create(:policy_version, number: 1)
    create(:policy_version, policy: "terms_of_service", number: 5)

    expect(described_class.current("code_of_conduct").number).to eq(2)
  end

  it "has no current version before one is published" do
    expect(described_class.current("code_of_conduct")).to be_nil
  end

  it "lists the newest number first" do
    first = create(:policy_version, number: 1)
    second = create(:policy_version, number: 2)

    expect(described_class.newest_first).to eq([ second, first ])
  end

  it "follows the closest lower number of the same policy" do
    create(:policy_version, number: 1)
    second = create(:policy_version, number: 2)
    create(:policy_version, policy: "terms_of_service", number: 3)
    fourth = create(:policy_version, number: 4)

    expect(fourth.previous).to eq(second)
  end

  it "has nothing before the first version" do
    create(:policy_version, policy: "terms_of_service", number: 1)
    version = create(:policy_version, number: 2)

    expect(version.previous).to be_nil
  end

  it "shows only the sections that are switched on" do
    version = version_with(1, section("about"), section("reporting", included: false))

    expect(version.shown_sections).to eq([ { "key" => "about", "heading" => "About", "html" => "<p>about</p>" } ])
  end

  it "counts every shown section as changed in the first version" do
    version = version_with(1, section("about"), section("expected"), section("reporting", included: false))

    expect(version.changed_headings).to eq([ "About", "Expected" ])
  end

  it "names a section whose text or heading changed, and no other" do
    version_with(1, section("about"), section("expected"), section("reporting"))

    version = version_with(2, section("about", html: "<p>New</p>"), section("expected"), section("reporting", heading: "Telling us"))

    expect(version.changed_headings).to eq([ "About", "Telling us" ])
  end

  it "names a section switched off" do
    version_with(1, section("about"), section("expected"))

    version = version_with(2, section("about"), section("expected", included: false))

    expect(version.changed_headings).to eq([ "Expected" ])
  end

  it "names a section added, and one removed by its old heading after the rest" do
    version_with(1, section("expected", heading: "Old ways"), section("about"))

    version = version_with(2, section("about"), section("reporting"))

    expect(version.changed_headings).to eq([ "Reporting", "Old ways" ])
  end

  it "never names a section that readers see in neither version" do
    version_with(1, section("about", included: false), section("expected", included: false))

    version = version_with(2, section("about", included: false, html: "<p>New</p>"), section("reporting", included: false))

    expect(version.changed_headings).to be_empty
  end

  it "sorts what readers would see changed into reworded, added and removed" do
    earlier = version_with(1, section("about"), section("expected"), section("photos", heading: "Photos"), section("help", heading: "Help"),
      section("hidden", included: false), section("gone", included: false))

    version = version_with(2, section("about"), section("expected", html: "<p>New</p>"), section("help", heading: "Getting help"),
      section("hidden", included: false, html: "<p>New</p>"), section("reporting"))

    expect(version.changes_since(earlier)).to eq(reworded: [ "Expected", "Getting help" ], added: [ "Reporting" ], removed: [ "Photos" ])
  end

  it "reads the agreement in force from the newest version of that policy" do
    since = Time.zone.local(2026, 3, 1, 12)
    create(:policy_version, number: 1)
    create(:policy_version, number: 2, agreement_since: since)
    create(:policy_version, policy: "terms_of_service", number: 3)

    expect(described_class.agreement_in_force("code_of_conduct")).to eq([ 2, since ])
  end

  it "has no agreement in force before a version is published" do
    expect(described_class.agreement_in_force("code_of_conduct")).to be_nil
  end

  it "has no agreement in force when the newest version carries none" do
    create(:policy_version, number: 1)
    create(:policy_version, number: 2, agreement_since: nil)

    expect(described_class.agreement_in_force("code_of_conduct")).to be_nil
  end

  it "reads the agreement in force without loading the text" do
    create(:policy_version)

    statements = statements_on_versions { described_class.agreement_in_force("code_of_conduct") }

    expect(statements).to contain_exactly(start_with('SELECT "policy_versions"."number", "policy_versions"."agreement_since" FROM'))
  end

  describe ".from_sections" do
    it "fills in the sections and facts of an unsaved version, reading the facts once" do
      facts = { "app_name" => "Example Club", "operator_contact" => "conduct@example.org" }
      allow(PolicyFacts).to receive(:current).and_return(facts)
      sections = [ written_section("about", "<p>{app_name}</p>", choice: "standard"), written_section("help", "<p>Ask Ana.</p>") ]

      version = described_class.from_sections(sections, policy: "code_of_conduct", number: 3, note: "Shorter")

      expect(version).to be_new_record.and have_attributes(policy: "code_of_conduct", number: 3, note: "Shorter")
      expect(version.sections).to eq([
        { "key" => "about", "heading" => "About", "choice" => "standard", "included" => true,
          "source" => "<p>{app_name}</p>", "html" => "<p>Example Club</p>" },
        { "key" => "help", "heading" => "Help", "choice" => "own", "included" => true,
          "source" => "<p>Ask Ana.</p>", "html" => "<p>Ask Ana.</p>" }
      ])
      expect(version.facts).to eq("app_name" => "Example Club")
      expect(PolicyFacts).to have_received(:current).once
    end

    it "keeps a switched-off section's text but not the facts only it uses" do
      allow(PolicyFacts).to receive(:current).and_return("app_name" => "Example Club")
      sections = [ written_section("about", "<p>Hi.</p>"), written_section("help", "<p>{app_name}</p>", shown: false) ]

      version = described_class.from_sections(sections, policy: "code_of_conduct", number: 1)

      expect(version.sections.last)
        .to include("included" => false, "source" => "<p>{app_name}</p>", "html" => "<p>Example Club</p>")
      expect(version.facts).to eq({})
    end
  end
end
