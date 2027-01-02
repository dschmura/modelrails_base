# A policy as the code describes it: its title, its sections and the words each is made of.
class PolicyDocument
  # The template's file, then the fork's.
  PATHS = %w[config/policies.yml config/policies.local.yml].map { |path| Rails.root.join(path) }.freeze
  LIST_TAGS = { "list" => "ul", "numbered" => "ol" }.freeze
  WORDS = [ "heading", "paragraphs", *LIST_TAGS.keys ].freeze
  # What a section may say besides its words, and the values each takes.
  OPTIONS = {
    "setting" => %w[deleted_after], "promise" => [ true, false ], "table" => %w[cookies], "pick" => [ true, false ]
  }.freeze
  # What a policy says besides its title and sections.
  SWITCHES = %w[agreement hidden_until_published].freeze
  # An editor keeps these for a section with one wording, and for an operator's own words.
  RESERVED_CHOICES = %w[standard own].freeze

  MARKERS = {
    app_name: "{app_name}", contact: "{operator_contact}", deleted_after: "{deleted_after}", backups_kept: "{backups_kept}",
    changes_kept: "{changes_kept}"
  }.freeze

  Section = Data.define(:key, :parts, :setting, :promise, :needs, :table, :wordings, :pick, :noted) do
    def self.described(key, description)
      raise ArgumentError, "#{key}: needs a heading" unless description.is_a?(Hash) && key?(description["heading"])

      refuse_words_outside_lists(key, description)
      description.except(*WORDS, "wordings").each do |name, value|
        raise ArgumentError, "#{key}: #{name}: #{value.inspect} means nothing here" unless known?(name, value)
      end
      raise ArgumentError, "#{key}: a section with a table can't be a promise" if description["table"] && description["promise"]
      raise ArgumentError, "#{key}: pick needs wordings to pick from" if description["pick"] && !description.key?("wordings")

      new(
        key: key, parts: description.except("needs", "note", "wordings", *OPTIONS.keys), setting: description["setting"],
        promise: description.fetch("promise", false), needs: description["needs"], table: description["table"],
        wordings: (wordings_in(key, description) if description.key?("wordings")),
        pick: description.fetch("pick", false), noted: description["note"]
      )
    end

    def self.known?(name, value)
      case name
      when "needs" then key?(value)
      when "note" then key?(value) || (value.is_a?(Hash) && value.keys.sort == %w[needs words] && value.values.all? { key?(it) })
      else OPTIONS[name]&.include?(value)
      end
    end

    def self.key?(value) = value.is_a?(String) && value.present?

    def self.refuse_words_outside_lists(place, description)
      kind, = description.slice("paragraphs", *LIST_TAGS.keys).find { |_, words| !words.is_a?(Array) }
      raise ArgumentError, "#{place}: #{kind} needs a list" if kind
    end

    def self.wordings_in(key, description)
      wordings = description["wordings"]
      raise ArgumentError, "#{key}: wordings needs at least two" unless wordings.is_a?(Hash) && wordings.size > 1

      other = description.keys & [ *WORDS - %w[heading], "setting", "table" ]
      raise ArgumentError, "#{key}: wordings can't be combined with #{other.to_sentence}" if other.any?

      wordings.to_h { |name, wording| [ name.to_s, checked_wording("#{key}: wordings: #{name}", name.to_s, wording) ] }
    end

    def self.checked_wording(place, name, wording)
      raise ArgumentError, "#{place} is a name the editor uses itself" if RESERVED_CHOICES.include?(name)
      raise ArgumentError, "#{place} needs a label" unless wording.is_a?(Hash) && key?(wording["label"])

      kinds = wording.keys - %w[label]
      unknown = kinds - (WORDS - %w[heading])
      raise ArgumentError, "#{place}: #{unknown.to_sentence} means nothing here" if unknown.any?
      raise ArgumentError, "#{place} needs words" if kinds.empty?

      refuse_words_outside_lists(place, wording)
      wording
    end
    private_class_method :known?, :key?, :refuse_words_outside_lists, :wordings_in, :checked_wording

    def promise? = promise

    def heading = word(parts.fetch("heading"))

    def choices = wordings ? wordings.keys : %w[standard]

    def choice = choices.first

    # Nil where an operator has to pick one.
    def starting_choice = (choice unless pick)

    # Operators read this and the note, so both are in the language they use the app in.
    def label(choice) = wordings&.key?(choice) ? I18n.t!(wordings[choice]["label"]) : nil

    def note
      key = noted.is_a?(Hash) ? (noted["words"] if met?(noted["needs"])) : noted
      I18n.t!(key) if key
    end

    # Asked only while nothing is published: nobody has made the promise yet.
    def shown? = !promise?

    def available? = met?(needs)

    # HTML that still holds names in braces, and is not yet cleaned. A time someone has chosen picks its own words.
    def source(wording = nil, **chosen)
      words_of(wording || choice).map { |kind, keys| markup(kind, keys, chosen) }.join
    end

    private

    def words_of(wording)
      raise ArgumentError, "#{key}: no such wording: #{wording.inspect}" unless choices.include?(wording)

      wordings ? wordings[wording].except("label") : parts.except("heading")
    end

    def markup(kind, keys, chosen)
      texts = keys.flat_map { |entry| html_for(entry, chosen) }
      return "" if texts.empty?
      return texts.map { |text| "<p>#{text}</p>" }.join if kind == "paragraphs"

      tag = LIST_TAGS.fetch(kind)
      "<#{tag}>#{texts.map { |text| "<li>#{text}</li>" }.join}</#{tag}>"
    end

    def met?(name)
      name.nil? || PolicyFacts.state(name).present?
    rescue KeyError
      raise ArgumentError, "#{key}: needs: PolicyFacts has no #{name.inspect}"
    end

    # An entry such as `deleted_after: some.key` has words of its own for each state PolicyFacts can be in.
    def html_for(entry, chosen)
      return met?(entry["needs"]) ? html_for(entry.fetch("words"), chosen) : [] if entry.is_a?(Hash) && entry.key?("needs")

      fact, key = entry.is_a?(Hash) ? entry.first : [ nil, entry ]
      texts = Array(word(fact ? "#{key}.#{PolicyFacts.state(fact, **chosen)}" : key, **MARKERS))
      key.end_with?("_html") ? texts : texts.map { |text| ERB::Util.html_escape(text) }
    end

    def word(key, **values) = I18n.t!(key, locale: I18n.default_locale, **values)
  end

  def self.all(paths: nil)
    (paths ? read(paths) : descriptions).map { |key, description| new(key, description) }
  end

  # Called at boot, so a mistake in either file stops the deploy and not every page.
  def self.load_descriptions
    @descriptions = read(PATHS).each { |key, description| new(key, description) }
  rescue ArgumentError, Psych::Exception => error
    raise ArgumentError, "#{PATHS.map { |path| path.relative_path_from(Rails.root) }.to_sentence}: #{error.message}"
  end

  # Where code reloads, an edited file shows without a restart.
  def self.descriptions
    return read(PATHS) if Rails.configuration.enable_reloading

    @descriptions || load_descriptions
  end

  def self.read(paths)
    template, *own = paths.map { |path| YAML.safe_load_file(path, freeze: true) || {} }
    own.reduce(template) { |merged, lists| with_own_sections(merged, lists) }
  end

  def self.find(key, paths: nil)
    wanted = key.to_s.tr("-", "_")
    all(paths: paths).find { |document| document.key == wanted } ||
      raise(ActiveRecord::RecordNotFound, "no policy called #{key}")
  end

  def self.with_own_sections(described, lists)
    raise ArgumentError, "expected policies by name, not #{lists.class.name.downcase}" unless lists.is_a?(Hash)

    lists.reduce(described) do |merged, (key, entry)|
      raise ArgumentError, "#{key}: an app can't add its own policy yet" unless merged.key?(key)

      merged.merge(key => merged[key].merge("sections" => (entry["sections"] if entry.is_a?(Hash))))
    end
  end
  private_class_method :descriptions, :read, :with_own_sections

  attr_reader :key

  def initialize(key, description)
    @key = key
    @description = description
    refuse_unknown_keys
    @asks_for_agreement = description.fetch("agreement", false)
    @hidden_until_published = description.fetch("hidden_until_published", false)
    raise ArgumentError, "needs sections" unless description["sections"].is_a?(Hash)

    @described = description["sections"].map { |name, parts| Section.described(name, parts) }
  rescue ArgumentError => error
    raise ArgumentError, "#{key}, #{error.message}"
  end

  # Without those about something this app doesn't have.
  def sections
    @sections ||= @described.select(&:available?)
  rescue ArgumentError => error
    raise ArgumentError, "#{key}, #{error.message}"
  end

  def to_param = key.dasherize

  def title = I18n.t!(@description.fetch("title"), locale: I18n.default_locale)

  def asks_for_agreement? = @asks_for_agreement

  def asks_before_publishing? = code_of_conduct?

  def available?
    !code_of_conduct? || Rails.configuration.x.code_of_conduct.required
  end

  def hidden_until_published? = @hidden_until_published

  # Takes the current version. Nil and the standard one both mean that nothing is published.
  def visible?(version)
    available? && (!hidden_until_published? || !!version&.persisted?)
  end

  def standard_agreement_since
    User.code_of_conduct_revised_on&.in_time_zone if code_of_conduct?
  rescue Date::Error
    nil
  end

  # What is shown while nothing is published, shaped like a published version.
  def standard_version
    PolicyVersion.from_sections(
      sections, policy: key, number: 0,
      published_at: standard_agreement_since, agreement_since: standard_agreement_since
    )
  end

  private

  def refuse_unknown_keys
    @description.except("title", "sections").each do |name, value|
      next if SWITCHES.include?(name) && [ true, false ].include?(value)

      raise ArgumentError, "#{name}: #{value.inspect} means nothing here"
    end
  end

  def code_of_conduct? = key == "code_of_conduct"
end
