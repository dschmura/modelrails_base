require "rails_helper"

RSpec.describe PolicyFacts do
  include RetentionPromises

  def words(key, **values) = I18n.t("policy_documents.facts.#{key}", **values)

  def deployed_with(**settings)
    cleared = ENV.to_h.except("DELETED_RETENTION_DAYS", "BACKUP_PATH", "BACKUP_RETENTION_DAYS", "OBJECT_STORAGE_BUCKET")
    stub_const("ENV", cleared.merge(settings.stringify_keys))
  end

  def with_app_name(locale, name)
    available = I18n.available_locales
    I18n.available_locales = available | [ locale ]
    I18n.backend.store_translations(locale, application: { name: name })
    yield
  ensure
    I18n.available_locales = available
    I18n.backend.reload!
  end

  it "holds the app's name and how to reach its operator" do
    allow(Rails.configuration.x.operator).to receive(:contact).and_return("conduct@example.org")

    facts = described_class.current

    expect(facts).to include("app_name" => I18n.t("application.name"), "operator_contact" => "conduct@example.org")
  end

  it "keeps the contact's place when none is set" do
    allow(Rails.configuration.x.operator).to receive(:contact).and_return(nil)

    facts = described_class.current

    expect(facts).to include("operator_contact" => nil)
  end

  it "reads the default locale while another is active" do
    name = I18n.t("application.name", locale: I18n.default_locale)

    with_app_name(:fr, "#{name} en français") do
      I18n.with_locale(:fr) { expect(described_class.current["app_name"]).to eq(name) }
    end
  end

  def both(name) = [ described_class.current[name], described_class.state(name) ]

  describe "how long deleted things are kept" do
    it "is the time in force: the deploy setting, then what is published" do
      deployed_with(DELETED_RETENTION_DAYS: "1")
      deployed = both("deleted_after")
      publish_retention(90, before: 1, at: 1.day.ago)

      expect([ deployed, both("deleted_after") ]).to eq([ [ words("days", count: 1), "days" ], [ words("days", count: 90), "days" ] ])
    end

    it "is looked up only for what depends on it" do
      asked = ->(&block) { count_queries_touching("policy_versions", &block) }

      others = %w[passwords backups_kept backup_bucket].sum { |name| asked.call { described_class.state(name) } }
      given = asked.call { described_class.state("deleted_after", deleted_after: 30) }

      expect([ others, given ]).to eq([ 0, 0 ])
      expect(asked.call { described_class.state("deleted_after") }).to be_positive
    end

    it "is a time someone has chosen but not published, when given one" do
      deployed_with

      facts = [ 60, "forever" ].map { described_class.current(deleted_after: it)["deleted_after"] }
      states = [ 60, "forever" ].map { described_class.state("deleted_after", deleted_after: it) }

      expect(facts).to eq([ words("days", count: 60), words("forever") ])
      expect(states).to eq(%w[days forever])
    end

    it "is the life of the app when told never, or when forever is published" do
      deployed_with(DELETED_RETENTION_DAYS: "never")
      deployed = both("deleted_after")
      publish_retention("forever", before: 30, at: 1.day.ago)

      expect([ deployed, both("deleted_after") ]).to all(eq([ words("forever"), "forever" ]))
    end

    it "has no words when it can't be read, so a line that mentions it is left out" do
      deployed_with(DELETED_RETENTION_DAYS: "30d")

      expect(both("deleted_after")).to eq([ nil, "unreadable" ])
    end
  end

  describe "how long backups are kept" do
    it "is the days a folder keeps them, 30 unless set" do
      deployed_with(BACKUP_PATH: "/backups")
      unset = both("backups_kept")
      deployed_with(BACKUP_PATH: "/backups", BACKUP_RETENTION_DAYS: "7")

      expect([ unset, both("backups_kept") ]).to eq([ [ words("days", count: 30), "days" ], [ words("days", count: 7), "days" ] ])
    end

    it "is the number given for a bucket, and has no words without one, since the app can't see the bucket's rule" do
      given, *ungiven = [ "60", "", "a month" ].map do |value|
        deployed_with(OBJECT_STORAGE_BUCKET: "example", BACKUP_RETENTION_DAYS: value)
        both("backups_kept")
      end

      expect(given).to eq([ words("days", count: 60), "days" ])
      expect(ungiven).to all(eq([ nil, "limited" ]))
    end

    it "has no words when a folder's setting can't be read, since no backup is deleted then" do
      deployed_with(BACKUP_PATH: "/backups", BACKUP_RETENTION_DAYS: "a month")

      expect(both("backups_kept")).to eq([ nil, "unreadable" ])
    end

    it "has neither words nor a state with backups off" do
      deployed_with

      expect(both("backups_kept")).to eq([ nil, nil ])
    end
  end

  it "has how long the record of changes is kept, as the job that clears it says, in months" do
    said = [ 12.months, 1.month, 365.days ].map do |window|
      stub_const("ActivityLogRetentionSweepJob::RETENTION_WINDOW", window)
      described_class.current["changes_kept"]
    end

    expect(said).to eq([ 12, 1, 12 ].map { words("months", count: it) })
  end

  it "takes any other value as its own state, and refuses a name it doesn't have" do
    allow(Rails.configuration.x.operator).to receive(:contact).and_return("conduct@example.org")

    expect(described_class.state("operator_contact")).to eq("conduct@example.org")
    expect { described_class.state("nope") }.to raise_error(KeyError)
  end

  it "knows when nobody can be written to, and says it in no words an operator could use" do
    states = [ nil, "", "conduct@example.org" ].map do |contact|
      allow(Rails.configuration.x.operator).to receive(:contact).and_return(contact)
      described_class.state("no_operator_contact")
    end

    expect(states).to eq([ true, true, false ])
    expect(described_class.current.keys).not_to include("no_operator_contact")
  end

  it "knows whom to write to without reading what was published" do
    allow(Rails.configuration.x.operator).to receive(:contact).and_return("conduct@example.org")
    contact = nil

    reads = count_queries_touching("policy_versions") { contact = described_class.state("operator_contact") }

    expect([ contact, reads ]).to eq([ "conduct@example.org", 0 ])
  end

  it "knows whether the app sets a cookie people can refuse, and says it in no words an operator could use" do
    both_ways = -> { %w[optional_cookies only_needed_cookies].map { described_class.state(it) } }

    list_only_necessary_cookies
    needed = both_ways.call
    list_optional_cookie
    optional = both_ways.call

    expect([ needed, optional ]).to eq([ [ false, true ], [ true, false ] ])
    expect(described_class.current.keys).not_to include("optional_cookies", "only_needed_cookies")
  end

  it "says each time in the default locale while another is active" do
    deployed_with(DELETED_RETENTION_DAYS: "90")
    allow(I18n).to receive(:t!).and_call_original

    described_class.current

    expect(I18n).to have_received(:t!).with("policy_documents.facts.days", hash_including(locale: I18n.default_locale))
  end
end
