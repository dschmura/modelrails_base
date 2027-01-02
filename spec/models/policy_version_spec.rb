require "rails_helper"

RSpec.describe PolicyVersion do
  def section(key, heading: key.titleize, html: "<p>#{key}</p>", included: true)
    { "key" => key, "heading" => heading, "choice" => "standard", "included" => included, "source" => html, "html" => html }
  end

  def listing(*names, **options) = section("list", **options).merge("rows" => names.map { { "name" => it } })

  def version_with(number, *sections) = create(:policy_version, number: number, sections: sections)

  def version_keeping(deleted_after) = build(:policy_version, settings: { "deleted_after" => deleted_after })

  def statements_on_versions
    statements = []
    record = ->(*, payload) { statements << payload[:sql] if payload[:name] != "SCHEMA" && payload[:sql].include?("policy_versions") }
    ActiveSupport::Notifications.subscribed(record, "sql.active_record") { yield }
    statements
  end

  def written_section(key, source, choice: "own", shown: true, setting: nil, table: nil)
    Struct.new(:key, :heading, :source, :choice, :shown?, :setting, :table).new(key, key.titleize, source, choice, shown, setting, table)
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

  it "can't have its settings changed once it is published" do
    version = create(:policy_version, settings: { "deleted_after" => { "days" => 90, "before" => 30 } })

    version.settings["deleted_after"]["days"] = 1

    expect { version.save! }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { version.update_column(:settings, {}) }.to raise_error(ActiveRecord::ActiveRecordError, /readonly/)
    expect(version.reload.settings).to eq("deleted_after" => { "days" => 90, "before" => 30 })
  end

  it "holds how long deleted things are kept, and how long they were kept before" do
    kept = [ { "days" => 30, "before" => "forever" }, { "days" => "forever", "before" => 90 }, { "days" => 1, "before" => 99_999 } ]

    versions = kept.map.with_index(1) { |deleted_after, number| version_keeping(deleted_after).tap { it.update!(number: number) } }

    expect(versions.map { it.reload.settings }).to eq(kept.map { { "deleted_after" => it } })
  end

  it "needs no setting" do
    expect(build(:policy_version, settings: {})).to be_valid
  end

  it "reads a version from before there were settings as having none" do
    id = described_class.connection.insert(<<~SQL)
      INSERT INTO policy_versions (policy, number, published_at, sections, created_at, updated_at)
      VALUES ('code_of_conduct', 1, '2026-12-01 12:00:00', '[]', '2026-12-01 12:00:00', '2026-12-01 12:00:00')
    SQL

    expect(described_class.find(id).settings).to eq({})
  end

  it "refuses a time that is neither a whole number of days nor forever" do
    times = [ 0, -1, "30", nil, 30.5, 30.0, true, "never", "Forever", "", [ 30 ], {} ]

    accepted = times.select do |time|
      version_keeping({ "days" => time, "before" => 30 }).valid? || version_keeping({ "days" => 30, "before" => time }).valid?
    end

    expect(accepted).to be_empty
  end

  it "refuses a time without the one before it, or with anything else beside it" do
    settings = [ { "days" => 30 }, { "before" => 30 }, {}, nil, 30, "forever", [], { "days" => 30, "before" => 30, "from" => 90 } ]

    accepted = settings.select { version_keeping(it).valid? }

    expect(accepted).to be_empty
    expect(version_keeping(nil).tap(&:valid?).errors).to be_of_kind(:settings, :invalid)
  end

  it "refuses a setting it doesn't know, since the deploy setting would then decide unseen" do
    known = { "deleted_after" => { "days" => 30, "before" => 30 } }

    accepted = [ { "Deleted_after" => known["deleted_after"] }, known.merge("theme" => "dark") ].select { build(:policy_version, settings: it).valid? }

    expect(accepted).to be_empty
  end

  it "refuses settings that aren't a list of names and values" do
    accepted = [ nil, [], "deleted_after", 30 ].select { build(:policy_version, settings: it).valid? }

    expect(accepted).to be_empty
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

  it "shows the rows of a section that has a table" do
    version = version_with(1, section("about"), listing("theme"))

    expect(version.shown_sections.pluck("rows")).to eq([ nil, [ { "name" => "theme" } ] ])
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

  it "names a section whose table was published with other rows" do
    versions = [ %w[theme], %w[theme visits], %w[theme visits] ].map.with_index(1) { |names, number| version_with(number, section("about"), listing(*names)) }

    expect(versions.drop(1).map(&:changed_headings)).to eq([ [ "List" ], [] ])
  end

  it "names the section that carries the time when only the time changed, even one switched off" do
    kept = ->(days) { { settings: { "deleted_after" => { "days" => days, "before" => 30 } } } }
    versions = [ [ 30, true ], [ 60, true ], [ 60, true ], [ 90, false ], [ 30, false ] ].map.with_index(1) do |(days, included), number|
      deleted = section("deleted", included: included).merge("setting" => "deleted_after")
      create(:policy_version, number: number, sections: [ section("about"), deleted ], **kept.(days))
    end

    expect(versions.drop(1).map(&:changed_headings)).to eq([ [ "Deleted" ], [], [ "Deleted" ], [ "Deleted" ] ])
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

  it "doesn't count other rows in a table as other words" do
    earlier = version_with(1, listing("theme"))

    other_rows = version_with(2, listing("theme", "visits"))
    other_words = version_with(3, listing("theme", html: "<p>New</p>"))

    expect([ other_rows, other_words ].map { it.changes_since(earlier)[:reworded] }).to eq([ [], [ "List" ] ])
  end

  it "counts a table gained or lost as a change for readers" do
    without = version_with(1, section("about"), section("list"))
    with = version_with(2, section("about"), listing("theme"))

    expect([ with.changes_since(without), without.changes_since(with) ]).to all(eq(reworded: [ "List" ], added: [], removed: []))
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

  describe ".newest_by_policy" do
    it "gives each policy's newest version, and nothing for one without any" do
      create(:policy_version, policy: "privacy", number: 1)
      newest_privacy = create(:policy_version, policy: "privacy", number: 2, agreement_since: nil)
      create(:policy_version, policy: "code_of_conduct", number: 1)
      newest_conduct = create(:policy_version, policy: "code_of_conduct", number: 3)
      create(:policy_version, policy: "another", number: 9)

      newest = described_class.newest_by_policy(%w[code_of_conduct privacy cookies])

      expect(newest).to eq("code_of_conduct" => newest_conduct, "privacy" => newest_privacy)
      expect(newest.transform_values(&:agreement_since)).to eq("code_of_conduct" => newest_conduct.agreement_since, "privacy" => nil)
    end

    it "asks once for them all, and leaves the words in the database" do
      create(:policy_version, policy: "privacy")
      create(:policy_version, policy: "code_of_conduct")

      statements = statements_on_versions { described_class.newest_by_policy(%w[code_of_conduct privacy]) }

      expect(statements.size).to eq(1)
      expect(statements.first).not_to match(/sections|\*/)
    end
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

    it "records which section carries a setting, and takes facts it is given" do
      sections = [ written_section("deleted", "<p>{deleted_after}</p>", setting: "deleted_after"), written_section("about", "<p>Hi.</p>") ]

      version = described_class.from_sections(sections, facts: { "deleted_after" => "60 days" }, policy: "privacy", number: 1)

      expect(version.sections.pluck("setting", "html")).to eq([ [ "deleted_after", "<p>60 days</p>" ], [ nil, "<p>Hi.</p>" ] ])
      expect(version.sections.last).not_to have_key("setting")
    end

    it "keeps the list of cookies with the section that has the table, and only there" do
      sections = [ written_section("about", "<p>Hi.</p>"), written_section("list", "", table: "cookies") ]

      about, list = described_class.from_sections(sections, policy: "cookies", number: 1).sections

      expect(list["rows"]).to eq(CookieList.rows)
      expect(about).not_to have_key("rows")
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
