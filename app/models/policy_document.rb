# A policy as the code describes it: its title, its sections and the words each is made of.
class PolicyDocument
  # The template's file, then the fork's.
  PATHS = %w[config/policies.yml config/policies.local.yml].map { |path| Rails.root.join(path) }.freeze
  LIST_TAGS = { "list" => "ul", "numbered" => "ol" }.freeze
  WORDS = [ "heading", "paragraphs", *LIST_TAGS.keys ].freeze
  # What a section may say besides its words, and the values each takes.
  OPTIONS = { "setting" => %w[deleted_after], "promise" => [ true, false ], "table" => %w[cookies] }.freeze

  MARKERS = {
    app_name: "{app_name}", contact: "{operator_contact}", deleted_after: "{deleted_after}", backups_kept: "{backups_kept}",
    changes_kept: "{changes_kept}"
  }.freeze

  Section = Data.define(:key, :parts, :setting, :promise, :needs, :table) do
    def self.described(key, description)
      description.except(*WORDS).each do |name, value|
        known = name == "needs" ? value.is_a?(String) && value.present? : OPTIONS[name]&.include?(value)
        raise ArgumentError, "#{key}: #{name}: #{value.inspect} means nothing here" unless known
      end
      raise ArgumentError, "#{key}: a section with a table can't be a promise" if description["table"] && description["promise"]

      new(
        key: key, parts: description.except("needs", *OPTIONS.keys), setting: description["setting"],
        promise: description.fetch("promise", false), needs: description["needs"], table: description["table"]
      )
    end

    def promise? = promise

    def heading = word(parts.fetch("heading"))

    def choice = "standard"

    # Asked only while nothing is published: nobody has made the promise yet.
    def shown? = !promise?

    def available? = met?(needs)

    # HTML that still holds names in braces, and is not yet cleaned. A time someone has chosen picks its own words.
    def source(**chosen)
      parts.except("heading").map { |kind, keys| markup(kind, keys, chosen) }.join
    end

    private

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

  def self.all(paths: PATHS)
    template, *own = paths.map { |path| YAML.safe_load_file(path) || {} }
    described = own.reduce(template) { |merged, lists| with_own_sections(merged, lists) }
    described.map { |key, description| new(key, description) }
  end

  def self.find(key, paths: PATHS)
    wanted = key.to_s.tr("-", "_")
    all(paths: paths).find { |document| document.key == wanted } ||
      raise(ActiveRecord::RecordNotFound, "no policy called #{key}")
  end

  def self.with_own_sections(described, lists)
    lists.reduce(described) do |merged, (key, entry)|
      raise ArgumentError, "#{key}: an app can't add its own policy yet" unless merged.key?(key)

      merged.merge(key => merged[key].merge("sections" => entry.to_h.fetch("sections")))
    end
  end
  private_class_method :with_own_sections

  attr_reader :key

  def initialize(key, description)
    @key = key
    @description = description
    @asks_for_agreement = description.fetch("agreement", false)
    @described = description.fetch("sections").map { |name, parts| Section.described(name, parts) }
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

  def available?
    !code_of_conduct? || Rails.configuration.x.code_of_conduct.required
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

  def code_of_conduct? = key == "code_of_conduct"
end
