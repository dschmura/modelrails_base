require "rails_helper"

# Reads one line at a time: a write through a variable or an association under
# another name, or one split over lines, gets past.
RSpec.describe "Code smell: policy version immutability" do
  writes = "(?:update_all|delete_all|destroy_all|delete_by|destroy_by|delete|touch_all|update_columns?|" \
    "update_counters|(?:increment|decrement|reset)_counters?|insert(?:_all)?!?|upsert(?:_all)?!?)"
  named = "\\b(?:PolicyVersion|policy_versions)\\b[^\\n]*"
  bulk_call = /#{named}(?:\.|&:)#{writes}(?!\w)/
  dependent = /#{named}(?:dependent:|:dependent\s*=>)\s*:(?:delete_all|destroy_all|delete|destroy|nullify)\b/
  raw_sql = /\b(?i:update(?:\s+or\s+\w+)?|delete\s+from|(?:insert(?:\s+or\s+\w+)?|replace)\s+into)\s+\W{0,2}policy_versions\b/
  anywhere = Regexp.union(bulk_call, dependent, raw_sql)
  # The model's own class methods need not name it, so there any such word counts.
  own_file = "app/models/policy_version.rb"
  in_own_file = Regexp.union(anywhere, /(?<!def )(?<!\w)#{writes}(?![\w:])/)

  it "sees every spelling it claims to cover" do
    planted = [
      'PolicyVersion.update_all(note: "x")',
      'PolicyVersion.of("x").delete_all',
      "PolicyVersion.newest_first.destroy_all",
      "PolicyVersion.delete_by(number: 1)",
      "PolicyVersion.destroy_by(number: 1)",
      "PolicyVersion.delete(version_id)",
      "PolicyVersion.where(number: 1).touch_all",
      'PolicyVersion.current("x").update_column(:note, "x")',
      'PolicyVersion.find(1).update_columns(note: "x")',
      "PolicyVersion.update_counters(1, number: 1)",
      "PolicyVersion.increment_counter(:number, 1)",
      "PolicyVersion.decrement_counter(:number, 1)",
      "PolicyVersion.reset_counters(1, :sections)",
      "PolicyVersion.insert(row)",
      "PolicyVersion.insert!(row)",
      "PolicyVersion.insert_all(rows)",
      "PolicyVersion.insert_all!(rows)",
      "PolicyVersion.upsert(row)",
      "PolicyVersion.upsert_all(rows)",
      "user.policy_versions.delete_all",
      "PolicyVersion.in_batches.each(&:delete_all)",
      "has_many :policy_versions, dependent: :delete_all",
      "has_many :policy_versions, :dependent => :delete_all",
      "has_many :policy_versions, dependent: :destroy_all",
      "has_many :policy_versions, dependent: :destroy",
      "has_many :policy_versions, dependent: :nullify",
      'has_one :latest, class_name: "PolicyVersion", dependent: :delete',
      "execute(\"UPDATE policy_versions SET note = 'x'\")",
      'execute("update or replace \"policy_versions\" set number = 1")',
      'execute("DELETE FROM policy_versions")',
      'execute("INSERT INTO policy_versions (number) VALUES (1)")',
      'execute("INSERT OR REPLACE INTO policy_versions (number) VALUES (1)")',
      'execute("REPLACE INTO policy_versions (number) VALUES (1)")'
    ]
    innocent = [
      "workspace.projects.delete_all",
      "PolicyVersion.current(document.key)",
      "redirect_to admin_policy_versions_path",
      "has_many :policy_versions",
      'execute("SELECT number FROM policy_versions")'
    ]

    missed = planted.grep_v(anywhere)
    wrongly_caught = innocent.grep(anywhere)

    expect(missed).to be_empty, "the guard no longer sees:\n  #{missed.join("\n  ")}"
    expect(wrongly_caught).to be_empty, "the guard wrongly catches:\n  #{wrongly_caught.join("\n  ")}"
  end

  it "sees a bulk write in the model's own file without the class being named" do
    planted = [
      'where(number: 1).update_all(note: "x")',
      "def self.purge = delete_all",
      "newest_first.each(&:delete)",
      "scope :purge, -> { delete_by(number: 1) }"
    ]
    innocent = [ "def delete", "def self.of(policy_key) = where(policy: policy_key.to_s)" ]

    missed = planted.grep_v(in_own_file)
    wrongly_caught = innocent.grep(in_own_file)

    expect(missed).to be_empty, "the guard no longer sees:\n  #{missed.join("\n  ")}"
    expect(wrongly_caught).to be_empty, "the guard wrongly catches:\n  #{wrongly_caught.join("\n  ")}"
  end

  it "no app or lib code changes or deletes published policy versions" do
    files = Dir[Rails.root.join("{app,lib}/**/*.{rb,rake}")].map { |file| Pathname(file).relative_path_from(Rails.root).to_s }

    offenders = files.flat_map do |file|
      pattern = file == own_file ? in_own_file : anywhere
      Rails.root.join(file).readlines.each_with_index.filter_map do |line, i|
        "#{file}:#{i + 1}: #{line.strip}" if !line.lstrip.start_with?("#") && line.match?(pattern)
      end
    end

    expect(files.size).to be >= 400
    expect(files).to include(own_file, "lib/tasks/admin.rake")
    expect(offenders).to be_empty,
      "A published policy version is kept as it was. Publish a new one instead:\n  #{offenders.join("\n  ")}"
  end
end
