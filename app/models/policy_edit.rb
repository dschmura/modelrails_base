# What an operator is changing in a policy, before it is published.
class PolicyEdit
  include ActiveModel::Model
  include ActiveModel::Attributes

  AGREEMENTS = %w[nobody everyone].freeze
  STOP_ASKING = "stop"
  USUAL_DAYS = [ 7, 14, 30, 60, 90, 180, 365 ].freeze
  REPAIR_GUIDE = "/docs/developer/operations#repairing-a-time-the-app-cant-read"

  class Section
    include ActiveModel::Model
    include ActiveModel::Attributes

    LONGEST_TEXT = 50_000

    attribute :choice, :string
    attribute :own_text, :string
    attribute :included, :boolean, default: true

    attr_accessor :described, :edit, :left_out, :reworded, :published
    delegate :key, :heading, :setting, :table, :promise?, :label, :note, to: :described

    # What the current version switched off stays off, so an older one doesn't bring its promise back unseen.
    def self.start(described, earlier, current)
      included = [ earlier, current ].compact.all? { |section| section["included"] }
      published = current.present? && current["included"]
      # A section switched off before anyone picked its wording was stored without a choice.
      choice = earlier&.dig("choice") || described.starting_choice
      choice = "own" unless choice.nil? || described.choices.include?(choice)
      own_text = choice == "own" ? earlier["source"] : described.source(choice)
      new(described: described, choice: choice, own_text: own_text, included: included, published: published)
    end

    def choices = [ *described.choices, "own" ]

    # People don't see it now, so nobody is held to it yet.
    def new_promise? = promise? && !published

    def choice=(value)
      raise ArgumentError, "no such choice: #{value.inspect}" unless choices.include?(value) || (value.nil? && may_be_unpicked?)

      super
    end

    # A form sends no choice for it then, and its digest still shows that it was there.
    def may_be_unpicked? = described.choices.many?

    def unpicked? = choice.nil?

    def own? = choice == "own"

    # A table says what the app does, so nobody can switch it off.
    def shown? = included == true || table.present?

    def too_long? = source.length > LONGEST_TEXT

    # Tells whether every ready-made wording still reads as it did when a form showed it.
    def digest
      facts = PolicyFacts.current
      wordings = described.choices.map { |choice| PolicyText.new(described.source(choice), facts: facts).to_html }
      Digest::SHA256.hexdigest([ heading, *wordings ].to_json)
    end

    def source = own? ? own_text.to_s : standard_source

    # The first wording while none is picked, or while the words are our own.
    def standard_source(wording = choice) = described.source(wording.presence_in(described.choices), **edit.chosen)

    # Our own words start as the standard ones, which the time chosen afterwards can contradict.
    def about_another_time?
      standard = [ DeletedRetention::DEFAULT_DAYS, PolicyVersion::FOREVER, nil ].map { |time| described.source(deleted_after: time) }
      others = (standard - [ standard_source ]).map { |source| letters(source) }
      others.include?(letters(own_text)) && letters(own_text) != letters(standard_source)
    end

    private

    # An editor writes the same words with other tags and spaces.
    def letters(source) = Nokogiri::HTML5.fragment(PolicyText.new(source, facts: {}).to_html).text.gsub(/[[:space:]]+/, "")
  end

  attribute :based_on, :integer
  attribute :note, :string
  attribute :agreement, :string
  # A number of days, or forever, as the form sends it.
  attribute :deleted_after, :string
  # Ticked beside forever, and not stored with the version.
  attribute :keep_forever, :boolean

  attr_accessor :document, :sections, :from_earlier

  validate :some_section_is_shown, :time_is_chosen, :wordings_are_picked, :own_texts_can_be_used
  validate :every_section_was_sent, :standard_wording_was_shown, :own_texts_match_the_time, :forever_has_a_reason, :note_says_what_changed, :agreement_is_chosen, :stored_times_can_be_read, :nobody_published_since, on: :publish

  def self.start(document, from: nil)
    current = PolicyVersion.current(document.key)
    earlier, latest = [ from || current, current ].map { |version| version&.sections.to_a.index_by { |section| section["key"] } }

    new(
      document: document, based_on: current&.number.to_i, from_earlier: from.present? && from != current,
      deleted_after: DeletedRetention.in_force&.to_s,
      sections: document.sections.map { |section| Section.start(section, earlier[section.key], latest[section.key]) }
    ).tap { |edit| edit.sections.each { |section| section.edit = edit } }
  end

  def sections_attributes=(attributes)
    sent = attributes.to_h.with_indifferent_access
    sections.each do |section|
      fields = sent.fetch(section.key, {})
      fields = fields.reverse_merge(choice: nil) if section.may_be_unpicked? && fields.key?(:digest)
      section.assign_attributes(
        **fields.slice(:choice, :own_text, :included), left_out: !fields.key?(:choice), reworded: fields[:digest] != section.digest
      )
    end
  end

  def sets_time? = document.sections.any? { |section| section.setting == "deleted_after" }

  # Nil when what was sent is neither whole days nor forever.
  def time
    return deleted_after if deleted_after == PolicyVersion::FOREVER

    deleted_after.to_i if deleted_after&.match?(/\A[1-9]\d{0,4}\z/)
  end

  # Fixing a typo needs no reason again once forever is in force.
  def forever_needs_reason? = DeletedRetention.in_force != PolicyVersion::FOREVER

  # Forever comes last, so nobody picks it on the way to another.
  def times_offered
    days = [ DeletedRetention.in_force, time ].grep(Integer)
    [ *(USUAL_DAYS | days).sort, PolicyVersion::FOREVER ]
  end

  # What the words are filled in with in place of the time in force.
  def chosen = sets_time? && time ? { deleted_after: time } : {}

  def facts = PolicyFacts.current(**chosen)

  # What the editor says can be written in this policy. Any other name still works in it.
  def offered_facts
    described = document.sections.flat_map { |section| [ section.setting, section.needs, *section.choices.flat_map { section.source(it).scan(PolicyText::MARKER).flatten } ] }
    facts.except(*(PolicyFacts::TIMES - described))
  end

  def first? = based_on.to_i.zero?

  # False until people are asked to agree for the first time. The code of conduct asks before anything is published.
  def asks_again? = document.asks_before_publishing? || read_current&.agreement_since.present?

  # Only once people are asked. For the code of conduct the setting decides.
  def may_stop_asking?(version = read_current)
    document.asks_for_agreement? && !document.asks_before_publishing? && version&.agreement_since.present?
  end

  # Goes by the version the form was opened on, so a later one is a mistake to read about and not a broken request.
  def agreements = may_stop_asking?(version_based_on) ? [ *AGREEMENTS, STOP_ASKING ] : AGREEMENTS

  def stale? = newer_version.present?

  def newer_version
    newer_than_this(read_current)
  end

  # What publishing would change in the current version if the operator typed nothing.
  # Not a section that differs only in the values named in apart_from.
  def app_changes(apart_from: [])
    current = read_current unless from_earlier
    return {} unless current

    self.class.start(document).to_version.changes_since(current.filled_with(facts.slice(*apart_from)))
  end

  # Only for a valid edit: text that can't be read raises here.
  def to_version
    PolicyVersion.from_sections(sections, facts: facts, policy: document.key, number: based_on.to_i + 1, note: note, settings: settings)
  end

  # The saved version, or nil with the reason in errors.
  def publish(by:)
    return unless valid?(:publish)

    version = to_version
    begin
      PolicyVersion.transaction { save_and_log(version, by: by) }
    rescue ActiveRecord::RecordNotUnique
      refuse_as_stale(newer_version || raise)
    end
  end

  private

  def version_based_on = PolicyVersion.of(document.key).find_by(number: based_on)

  def read_current = PolicyVersion.uncached { PolicyVersion.current(document.key) }

  def newer_than_this(current)
    current if current && current.number != based_on.to_i
  end

  # The uncached read takes the write lock, opening the transaction doesn't. A time from before that wait is too early.
  def save_and_log(version, by:)
    current = read_current
    newer = newer_than_this(current)
    return refuse_as_stale(newer) if newer

    now = Time.current
    version.settings = settings
    version.update!(
      number: current&.number.to_i + 1, publisher: by, published_at: date_of(version, now), agreement_since: agreement_since(current, now)
    )
    log(version, after: current, by: by)
    version
  end

  def settings = sets_time? && time ? { "deleted_after" => { "days" => time, "before" => time_before } } : {}

  # While it can't be read nothing is removed, which is what forever promises.
  def time_before = DeletedRetention.in_force || PolicyVersion::FOREVER

  # DeletedRetention reads its promises in the order of their dates, and a clock can be set back.
  def date_of(version, now)
    return now unless version.settings.key?("deleted_after")

    [ now, DeletedRetention.last_published_at ].compact.max
  end

  def agreement_since(current, now)
    return unless document.asks_for_agreement?
    return if agreement == STOP_ASKING
    return now if agreement == "everyone"

    current&.agreement_since || (standard_agreement_since(now) if document.asks_before_publishing?)
  end

  # A date still ahead would ask everyone again, so every agreement counts instead.
  def standard_agreement_since(now)
    since = document.standard_agreement_since || now
    since > now ? Time.zone.at(0) : since
  end

  def log(version, after:, by:)
    ActivityLog.create!(
      action: "policy.published", actor: by, trackable: version, visibility: "admin", workspace_id: nil,
      metadata: { changes: { document.title => [ after&.number.to_i, version.number ] } }
    )
  end

  def refuse_as_stale(newer)
    add_published_since(newer)
    nil
  end

  def some_section_is_shown
    errors.add(:base, I18n.t("policy_documents.policy_edit.no_sections")) if sections.none?(&:shown?)
  end

  def wordings_are_picked
    sections.select { |section| section.unpicked? && section.shown? }.each do |section|
      message = I18n.t("policy_documents.policy_edit.no_choice", heading: section.heading)
      errors.add(:base, message, field: "#{section.key}_section")
    end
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
    text = PolicyText.new(section.source, facts: facts)
    empty = text.blank?
    unknown = text.unknown_markers
  rescue ArgumentError # PolicyText refuses deep nesting, and its parser refuses hundreds of attributes.
    add_to_section(section, I18n.t("policy_documents.policy_edit.unreadable", heading: section.heading))
  else
    return unless section.shown?

    add_to_section(section, I18n.t("policy_documents.policy_edit.empty", heading: section.heading)) if empty && !section.table
    unknown.each do |marker|
      add_to_section(section, I18n.t("policy_documents.policy_edit.unknown_word", heading: section.heading, marker: marker))
    end
  end

  def add_to_section(section, message)
    errors.add(:base, message, field: "#{section.key}_own_text")
  end

  def own_texts_match_the_time
    return unless sets_time? && time

    sections.select { |section| section.own? && section.shown? && !section.too_long? }.each do |section|
      next unless section.about_another_time?

      add_to_section(section, I18n.t("policy_documents.policy_edit.another_time", heading: section.heading))
    rescue ArgumentError # Said already by own_texts_can_be_used.
      next
    end
  end

  # The app may have gained a section while the form was open.
  def every_section_was_sent
    sections.select(&:left_out).each do |section|
      message = I18n.t("policy_documents.policy_edit.not_seen", heading: section.heading)
      errors.add(:base, message, field: "#{section.key}_section")
    end
  end

  def standard_wording_was_shown
    sections.select { |section| section.reworded && section.shown? && !section.own? && !section.left_out }.each do |section|
      message = I18n.t("policy_documents.policy_edit.reworded", heading: section.heading)
      errors.add(:base, message, field: "#{section.key}_section")
    end
  end

  def note_says_what_changed
    return if first? || note.present?

    errors.add(:base, I18n.t("policy_documents.policy_edit.no_note"), field: "note")
  end

  def time_is_chosen
    return if !sets_time? || time

    errors.add(:base, I18n.t("policy_documents.policy_edit.no_time"), field: "deleted_after")
  end

  # Nothing is removed until it is repaired, so a page with a new time would not be true.
  def stored_times_can_be_read
    broken = (DeletedRetention.unreadable_version if sets_time?) or return

    name = PolicyDocument.all.find { |document| document.key == broken.policy }&.title || broken.policy
    errors.add(:base, I18n.t("policy_documents.policy_edit.broken_version", number: broken.number, name: name), guide: REPAIR_GUIDE)
  end

  def forever_has_a_reason
    return unless sets_time? && time == PolicyVersion::FOREVER && !keep_forever && forever_needs_reason?

    errors.add(:base, I18n.t("policy_documents.policy_edit.no_reason"), field: "keep_forever")
  end

  def agreement_is_chosen
    return if !document.asks_for_agreement? || agreements.include?(agreement)

    errors.add(:base, I18n.t("policy_documents.policy_edit.no_agreement"), field: "agreement")
  end

  def nobody_published_since
    newer = newer_version
    add_published_since(newer) if newer
  end

  def add_published_since(newer)
    message = I18n.t(
      "policy_documents.policy_edit.published_since",
      name: newer.publisher_name.presence || I18n.t("policy_documents.policy_edit.someone"),
      number: newer.number, date: I18n.l(newer.published_at.to_date, format: :long)
    )
    errors.add(:base, message, newer: newer)
  end
end
