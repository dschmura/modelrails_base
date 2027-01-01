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

  describe "how long deleted things are kept" do
    it "is the time in force: the deploy setting, then what is published" do
      deployed_with(DELETED_RETENTION_DAYS: "1")
      deployed = described_class.current["deleted_after"]
      publish_retention(90, before: 1, at: 1.day.ago)

      expect([ deployed, described_class.current["deleted_after"] ]).to eq([ words("days", count: 1), words("days", count: 90) ])
    end

    it "is forever when told never, or when forever is published" do
      deployed_with(DELETED_RETENTION_DAYS: "never")
      deployed = described_class.current["deleted_after"]
      publish_retention("forever", before: 30, at: 1.day.ago)

      expect([ deployed, described_class.current["deleted_after"] ]).to all(eq(words("forever")))
    end

    it "isn't called forever when it can't be read" do
      deployed_with(DELETED_RETENTION_DAYS: "30d")

      expect(described_class.current["deleted_after"]).to eq(words("unset"))
    end
  end

  describe "how long backups are kept" do
    it "is the days a folder keeps them, 30 unless set" do
      deployed_with(BACKUP_PATH: "/backups")
      unset = described_class.current["backups_kept"]
      deployed_with(BACKUP_PATH: "/backups", BACKUP_RETENTION_DAYS: "7")

      expect([ unset, described_class.current["backups_kept"] ]).to eq([ words("days", count: 30), words("days", count: 7) ])
    end

    it "is the storage provider's own rule with a bucket, whatever number is set" do
      deployed_with(OBJECT_STORAGE_BUCKET: "example", BACKUP_RETENTION_DAYS: "7")

      expect(described_class.current["backups_kept"]).to eq(words("storage_provider"))
    end

    it "gives no number when the setting can't be read, since no backup is deleted then" do
      deployed_with(BACKUP_PATH: "/backups", BACKUP_RETENTION_DAYS: "a month")

      expect(described_class.current["backups_kept"]).to eq(words("unset"))
    end

    it "has no value with backups off" do
      deployed_with

      expect(described_class.current).to include("backups_kept" => nil)
    end
  end

  it "says each time in the default locale while another is active" do
    deployed_with(DELETED_RETENTION_DAYS: "90")
    allow(I18n).to receive(:t!).and_call_original

    described_class.current

    expect(I18n).to have_received(:t!).with("policy_documents.facts.days", hash_including(locale: I18n.default_locale))
  end
end
