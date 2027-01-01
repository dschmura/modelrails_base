require "rails_helper"

RSpec.describe "The privacy policy's words", type: :model do
  def document
    file = Tempfile.new([ "policies", ".yml" ])
    file.write(<<~YAML)
      privacy:
        title: privacy_policy.deleted.heading
        sections:
          deleted: { heading: privacy_policy.deleted.heading, paragraphs: [deleted_after: privacy_policy.deleted.body] }
          backups: { heading: privacy_policy.backups.heading, paragraphs: [backups_kept: privacy_policy.backups.body], needs: backups_kept }
    YAML
    file.close
    PolicyDocument.find("privacy", paths: [ file.path ])
  end

  def words_with(**settings)
    cleared = ENV.to_h.except("DELETED_RETENTION_DAYS", "BACKUP_PATH", "BACKUP_RETENTION_DAYS", "OBJECT_STORAGE_BUCKET")
    stub_const("ENV", cleared.merge(settings.stringify_keys))
    document.standard_version.sections.to_h { |section| [ section["key"], Nokogiri::HTML5.fragment(section["html"]).text ] }
  end

  def words(key, **values) = I18n.t("privacy_policy.#{key}", **values)

  def days(count) = I18n.t("policy_documents.facts.days", count: count)

  it "say how long deleted things are kept only while the app removes them" do
    said = [ "", "90", "never", "soon" ].map { words_with(DELETED_RETENTION_DAYS: it)["deleted"] }

    expect(said).to eq([
      words("deleted.body.days", deleted_after: days(30)), words("deleted.body.days", deleted_after: days(90)),
      words("deleted.body.forever"), words("deleted.body.unreadable")
    ])
  end

  it "say how long backups are kept as a folder keeps them, and never guess for a bucket" do
    settings = [ { BACKUP_PATH: "/backups" }, { BACKUP_PATH: "/backups", BACKUP_RETENTION_DAYS: "soon" },
      { OBJECT_STORAGE_BUCKET: "example", BACKUP_RETENTION_DAYS: "60" }, { OBJECT_STORAGE_BUCKET: "example" } ]

    said = settings.map { words_with(**it)["backups"] }

    expect(said).to eq([
      words("backups.body.days", backups_kept: days(30)), words("backups.body.unreadable"),
      words("backups.body.days", backups_kept: days(60)), words("backups.body.limited")
    ])
  end

  it "say nothing about backups while there are none" do
    expect(words_with.keys).to eq(%w[deleted])
  end
end
