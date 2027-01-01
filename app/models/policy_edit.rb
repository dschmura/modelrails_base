# What an operator is changing in a policy, before it is published.
class PolicyEdit
  include ActiveModel::Model
  include ActiveModel::Attributes

  AGREEMENTS = %w[nobody everyone].freeze

  class Section
    include ActiveModel::Model
    include ActiveModel::Attributes

    CHOICES = %w[standard own].freeze
    LONGEST_TEXT = 50_000

    attribute :choice, :string, default: "standard"
    attribute :own_text, :string
    attribute :included, :boolean, default: true

    attr_accessor :described
    delegate :key, :heading, to: :described

    def self.start(described, earlier)
      return new(described: described, own_text: described.source) unless earlier

      own_text = earlier["choice"] == "own" ? earlier["source"] : described.source
      new(described: described, choice: earlier["choice"], own_text: own_text, included: earlier["included"])
    end

    def choice=(value)
      raise ArgumentError, "no such choice: #{value.inspect}" unless CHOICES.include?(value.to_s)

      super
    end

    def own? = choice == "own"

    def shown? = included == true

    def too_long? = source.length > LONGEST_TEXT

    def source = own? ? own_text.to_s : described.source
  end

  attribute :based_on, :integer
  attribute :note, :string
  attribute :agreement, :string

  attr_accessor :document, :sections

  validate :some_section_is_shown, :own_texts_can_be_used
  validate :note_says_what_changed, :agreement_is_chosen, :nobody_published_since, on: :publish

  def self.start(document, from: nil)
    current = PolicyVersion.current(document.key)
    earlier = (from || current)&.sections.to_a.index_by { |section| section["key"] }

    new(
      document: document, based_on: current&.number.to_i,
      sections: document.sections.map { |section| Section.start(section, earlier[section.key]) }
    )
  end

  def sections_attributes=(attributes)
    sent = attributes.to_h.with_indifferent_access
    sections.each do |section|
      section.assign_attributes(sent[section.key].slice(:choice, :own_text, :included)) if sent.key?(section.key)
    end
  end

  def first? = based_on.to_i.zero?

  def stale? = newer_version.present?

  def newer_version
    current = PolicyVersion.uncached { PolicyVersion.current(document.key) }
    current if current && current.number != based_on.to_i
  end

  # Only for a valid edit: text that can't be read raises here.
  def to_version
    facts = PolicyFacts.current
    texts = sections.index_with { |section| PolicyText.new(section.source, facts: facts) }

    PolicyVersion.new(
      policy: document.key, number: based_on.to_i + 1, note: note,
      sections: texts.map { |section, text| entry(section, text) },
      facts: texts.select { |section, _| section.shown? }.values.map(&:facts_used).reduce({}, :merge)
    )
  end

  private

  def entry(section, text)
    {
      "key" => section.key, "heading" => section.heading, "choice" => section.choice, "included" => section.shown?,
      "source" => section.source, "html" => text.to_html
    }
  end

  def some_section_is_shown
    errors.add(:base, I18n.t("policy_documents.policy_edit.no_sections")) if sections.none?(&:shown?)
  end

  def own_texts_can_be_used
    sections.select(&:own?).each do |section|
      if section.too_long?
        add_to_section(section, I18n.t("policy_documents.policy_edit.too_long", heading: section.heading))
      else
        check_own_text(section)
      end
    end
  end

  def check_own_text(section)
    text = PolicyText.new(section.source)
    empty = text.blank?
    unknown = text.unknown_markers
  rescue ArgumentError # The parser refuses very deep nesting and hundreds of attributes.
    add_to_section(section, I18n.t("policy_documents.policy_edit.unreadable", heading: section.heading))
  else
    return unless section.shown?

    add_to_section(section, I18n.t("policy_documents.policy_edit.empty", heading: section.heading)) if empty
    unknown.each do |marker|
      add_to_section(section, I18n.t("policy_documents.policy_edit.unknown_word", heading: section.heading, marker: marker))
    end
  end

  def add_to_section(section, message)
    errors.add(:base, message, field: "#{section.key}_own_text")
  end

  def note_says_what_changed
    return if first? || note.present?

    errors.add(:base, I18n.t("policy_documents.policy_edit.no_note"), field: "note")
  end

  def agreement_is_chosen
    return if AGREEMENTS.include?(agreement)

    errors.add(:base, I18n.t("policy_documents.policy_edit.no_agreement"), field: "agreement")
  end

  def nobody_published_since
    newer = newer_version or return

    errors.add(:base, I18n.t(
      "policy_documents.policy_edit.published_since",
      name: newer.publisher_name.presence || I18n.t("policy_documents.policy_edit.someone"),
      number: newer.number, date: I18n.l(newer.published_at.to_date, format: :long)
    ))
  end
end
