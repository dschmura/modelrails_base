# A policy as the code describes it: its sections and the words each is made of.
class PolicyDocument
  # The template's file, then the fork's.
  PATHS = %w[config/policies.yml config/policies.local.yml].map { |path| Rails.root.join(path) }.freeze
  LIST_TAGS = { "list" => "ul", "numbered" => "ol" }.freeze

  Section = Data.define(:key, :parts) do
    def heading = word(parts.fetch("heading"))

    # HTML that still holds {app_name} and {operator_contact}, and is not yet cleaned.
    def source
      parts.except("heading").map { |kind, keys| markup(kind, keys) }.join
    end

    private

    def markup(kind, keys)
      texts = keys.flat_map { |key| html_for(key) }
      return texts.map { |text| "<p>#{text}</p>" }.join if kind == "paragraphs"

      tag = LIST_TAGS.fetch(kind)
      "<#{tag}>#{texts.map { |text| "<li>#{text}</li>" }.join}</#{tag}>"
    end

    def html_for(key)
      texts = Array(word(key, app_name: "{app_name}", contact: "{operator_contact}"))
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

  attr_reader :key, :sections

  def initialize(key, description)
    @key = key
    @asks_for_agreement = description.fetch("agreement", false)
    @sections = description.fetch("sections").map { |name, parts| Section.new(key: name, parts: parts) }
  end

  def to_param = key.dasherize

  def title = I18n.t!("policy_documents.#{key}.title", locale: I18n.default_locale)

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
    facts = PolicyFacts.current
    texts = sections.map { |section| PolicyText.new(section.source, facts: facts) }

    PolicyVersion.new(
      policy: key, number: 0,
      published_at: standard_agreement_since, agreement_since: standard_agreement_since,
      sections: sections.zip(texts).map { |section, text| standard_entry(section, text) },
      facts: texts.map(&:facts_used).reduce({}, :merge)
    )
  end

  private

  def code_of_conduct? = key == "code_of_conduct"

  def standard_entry(section, text)
    {
      "key" => section.key, "heading" => section.heading, "choice" => "standard", "included" => true,
      "source" => section.source, "html" => text.to_html
    }
  end
end
