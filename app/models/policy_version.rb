# One publishing of a policy. Its sections are kept as they read that day; the title is always the current one.
class PolicyVersion < ApplicationRecord
  COMPARED = %w[heading html included rows].freeze
  FOREVER = "forever"

  belongs_to :publisher, class_name: "User", optional: true
  encrypts :publisher_name

  validate :settings_are_known

  before_create :snapshot_publisher_name

  scope :newest_first, -> { order(number: :desc) }

  def self.of(policy_key) = where(policy: policy_key.to_s)

  def self.current(policy_key) = of(policy_key).newest_first.first

  # For a list, which shows no words: they can be long.
  def self.current_without_words(policy_key) = select(column_names - %w[sections]).current(policy_key)

  def self.agreement_in_force(policy_key)
    number, since = of(policy_key).newest_first.pick(:number, :agreement_since)
    [ number, since ] if since
  end

  # Each policy's newest number and agreement date, by its key, in one query.
  def self.newest_by_policy(policy_keys)
    newest = where(policy: policy_keys).group(:policy).select(:policy, arel_table[:number].maximum)
    select(:id, :policy, :number, :agreement_since).where("(policy, number) IN (?)", newest).index_by(&:policy)
  end

  # How long deleted things are kept from this version on, and how long they were kept until then.
  def self.deleted_after?(value)
    value.is_a?(Hash) && value.keys.sort == %w[before days] &&
      value.values.all? { |time| time == FOREVER || (time.is_a?(Integer) && time.positive?) }
  end

  # Unsaved. Each section answers key, heading, choice, shown?, source, setting and table.
  def self.from_sections(sections, facts: PolicyFacts.current, **attributes)
    texts = sections.map { |section| PolicyText.new(section.source, facts: facts) }
    shown = sections.zip(texts).filter_map { |section, text| text if section.shown? }

    new(
      **attributes,
      sections: sections.zip(texts).map { |section, text| entry(section, text) },
      facts: shown.map(&:facts_used).reduce({}, :merge)
    )
  end

  def self.entry(section, text)
    {
      "key" => section.key, "heading" => section.heading, "choice" => section.choice, "included" => section.shown?,
      "source" => section.source, "html" => text.to_html, "setting" => section.setting,
      "rows" => (CookieList.rows if section.table)
    }.compact
  end
  private_class_method :entry

  def readonly? = persisted?

  # Rails doesn't ask readonly? in these two; decrement! goes through increment!.
  def delete = readonly? ? raise(ActiveRecord::ReadOnlyRecord) : super

  def increment!(...) = readonly? ? raise(ActiveRecord::ReadOnlyRecord) : super

  def document = PolicyDocument.find(policy)

  def previous = self.class.of(policy).where(number: ...number).newest_first.first

  def to_param = number.to_s

  # A number of days, forever, or nil when this version holds no time or one that can't be read.
  def time_kept
    settings["deleted_after"]["days"] if settings.is_a?(Hash) && self.class.deleted_after?(settings["deleted_after"])
  end

  # How PolicyFacts words the time a section is about. Nil for the standard wording, which says it already.
  def time_beside(section_key)
    section = sections.find { |candidate| candidate["key"] == section_key }
    return if section["setting"] != "deleted_after" || section["choice"] != "own" || settings == {}

    PolicyFacts.state("deleted_after", deleted_after: time_kept)
  end

  def sets_time_in?(section_key) = sections.any? { |section| section.values_at("key", "setting") == [ section_key, "deleted_after" ] }

  # Policies are written in one language, so there is no column for it.
  def locale = I18n.default_locale

  def shown_sections
    sections.select { |section| section["included"] }.map { |section| section.slice("key", "heading", "html", "rows") }
  end

  # A list hands over the version before each one, which saves a query for every row.
  def changed_headings(since: previous)
    return shown_sections.pluck("heading") unless since

    headings_changed_from(since) + headings_removed_since(since)
  end

  # Headings, for what readers see: a section switched off counts as not there. A table gained or lost counts, other rows in it don't.
  def changes_since(earlier)
    was, now = [ earlier, self ].map { |version| version.shown_sections.index_by { |section| section["key"] } }
    {
      reworded: now.filter_map { |key, section| section["heading"] if was.key?(key) && as_compared(was[key]) != as_compared(section) },
      added: now.except(*was.keys).values.pluck("heading"),
      removed: was.except(*now.keys).values.pluck("heading")
    }
  end

  # Unsaved: the same words, with these values in place of those they were published with.
  def filled_with(values)
    return self if values.empty?

    filled = sections.map { |section| section.merge("html" => PolicyText.new(section["source"], facts: facts.merge(values)).to_html) }
    self.class.new(sections: filled)
  end

  private

  def settings_are_known
    known = settings.is_a?(Hash) && settings.all? { |name, value| name == "deleted_after" && self.class.deleted_after?(value) }
    errors.add(:settings, :invalid) unless known
  end

  def as_compared(section) = section.merge("rows" => section["rows"].present?)

  def headings_changed_from(earlier)
    was = earlier.sections.index_by { |section| section["key"] }
    sections.filter_map do |section|
      old = was[section["key"]]
      next section["heading"] if section["setting"] && time_kept != earlier.time_kept
      next unless section["included"] || old&.fetch("included")

      section["heading"] if old&.values_at(*COMPARED) != section.values_at(*COMPARED)
    end
  end

  def headings_removed_since(earlier)
    kept = sections.pluck("key")
    earlier.shown_sections.reject { |section| kept.include?(section["key"]) }.pluck("heading")
  end

  def snapshot_publisher_name
    self.publisher_name = publisher.full_name if publisher
  end
end
