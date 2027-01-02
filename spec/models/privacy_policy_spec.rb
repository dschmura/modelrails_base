require "rails_helper"

RSpec.describe "The privacy policy's words", type: :model do
  include RetentionPromises

  # The template's own list, whatever an app replaces it with.
  def document = PolicyDocument.find("privacy", paths: [ Rails.root.join("config/policies.yml") ])

  def version_with(contact: nil, **settings)
    allow(Rails.configuration.x.operator).to receive(:contact).and_return(contact)
    cleared = ENV.to_h.except("DELETED_RETENTION_DAYS", "BACKUP_PATH", "BACKUP_RETENTION_DAYS", "OBJECT_STORAGE_BUCKET")
    stub_const("ENV", cleared.merge(settings.stringify_keys))
    document.standard_version
  end

  def words_with(**settings)
    version_with(**settings).shown_sections.to_h { |section| [ section["key"], Nokogiri::HTML5.fragment(section["html"]).text ] }
  end

  def words(key, **values) = I18n.t("privacy_policy.#{key}", **values)

  it "say how long deleted things are kept only while the app removes them" do
    said = [ "", "90", "never", "soon" ].map { words_with(DELETED_RETENTION_DAYS: it)["deleted"] }

    expect(said).to eq([
      *[ 30, 90 ].map { |days| words("deleted.body.days", deleted_after: days_in_words(days), changes_kept: I18n.t("policy_documents.facts.months", count: 12)) },
      words("deleted.body.forever"), words("deleted.body.unreadable")
    ])
  end

  it "say how long backups are kept as a folder keeps them, and never guess for a bucket" do
    settings = [ { BACKUP_PATH: "/backups" }, { BACKUP_PATH: "/backups", BACKUP_RETENTION_DAYS: "soon" },
      { OBJECT_STORAGE_BUCKET: "example", BACKUP_RETENTION_DAYS: "60" }, { OBJECT_STORAGE_BUCKET: "example" } ]

    said = settings.map { words_with(**it)["backups"] }

    expect(said).to eq([
      words("backups.body.days", backups_kept: days_in_words(30)), words("backups.body.unreadable"),
      words("backups.body.days", backups_kept: days_in_words(60)), words("backups.body.limited")
    ])
  end

  it "say the app keeps when someone agreed, whether or not the app asks anyone now" do
    said = [ true, false ].map do |required|
      conduct_required(required)
      words_with["account"].include?(words("account.agreed"))
    end

    expect(said).to eq([ true, true ])
  end

  it "name the password check only while people can have passwords" do
    said = %i[enabled disabled].map do |passwords|
      allow(Rails.configuration.x.authentication).to receive(:passwords).and_return(passwords)
      words_with["others"].include?(words("others.passwords"))
    end

    expect(said).to eq([ true, false ])
  end

  it "name a storage service only when backups go to one" do
    settings = [ {}, { BACKUP_PATH: "/backups" }, { OBJECT_STORAGE_BUCKET: "example" } ]

    said = settings.map { words_with(**it)["others"].include?(words("others.backups")) }

    expect(said).to eq([ false, false, true ])
  end

  it "say nothing about backups while there are none" do
    expect(words_with.keys).to include("deleted", "browser")
    expect(words_with.keys).not_to include("backups")
  end

  it "promise nothing before an operator publishes" do
    version = version_with(contact: "help@example.com")

    hidden = version.sections.reject { |section| section["included"] }

    expect(hidden.pluck("key")).to eq(%w[sales requests])
    expect(version.shown_sections.pluck("heading")).not_to include(words("sales.heading"), words("requests.heading"))
  end

  it "offer to take requests only where there is someone to write to" do
    with_contact, without = [ "help@example.com", nil ].map { version_with(contact: it).sections }

    expect(with_contact.find { it["key"] == "requests" }["html"]).to include('href="mailto:help@example.com"')
    expect(without.pluck("key")).not_to include("requests")
  end

  it "never ask anyone to agree" do
    expect(document.asks_for_agreement?).to be(false)
  end

  it "are all on the page, each in the app's own name for things", :template_only do
    listed = YAML.safe_load_file(Rails.root.join("config/policies.yml")).dig("privacy", "sections").values
    named = listed.flat_map { |section| section.values_at("heading", "paragraphs", "list").flatten.compact }.map { it.is_a?(Hash) ? it["words"] || it.values.sole : it }

    written = I18n.t!("privacy_policy").except(:title).flat_map { |section, texts| texts.keys.map { |text| "privacy_policy.#{section}.#{text}" } }

    expect(named).to match_array(written)
    expect(words_with.values.join).to include(I18n.t("application.name"))
    expect(words_with.values.join).not_to include("{")
  end

  it "follow an app that calls its workspaces and projects something else", :template_only do
    override = Tempfile.new([ "vocabulary", ".yml" ]).tap { it.write("workspace: { singular: course, plural: courses }\nproject: { singular: team, plural: teams }") }.tap(&:close)
    Vocabulary.reload!(override: Pathname(override.path))

    said = [ "", "never", "soon" ].map { words_with(DELETED_RETENTION_DAYS: it, BACKUP_PATH: "/backups").values.join(" ") }

    expect(said).to all(include("same course", "its team", "In teams", "courses").and(satisfy { !it.match?(/workspace|project/i) }))
  ensure
    Vocabulary.reload!
  end
end
