# A policy's words as everyone reads them: {app_name} and the like filled in, and only safe HTML left.
class PolicyText
  DEEPEST = 30
  MARKER = /\{([^{}]+)\}/
  BLOCKS = %w[p li h3 blockquote].freeze
  OTHER_HEADINGS = "h1, h2, h4, h5, h6".freeze
  REMOVED_WITH_CONTENTS = "script, style, svg, math".freeze
  VISIBLE = /[^[:space:][:cntrl:]\p{Default_Ignorable_Code_Point}]/

  class Scrubber < Rails::HTML::PermitScrubber
    TAGS = %w[p br h3 ul ol li strong em a blockquote].freeze
    # Browsers read "/\" as "//", and drop tabs and newlines, so "/<tab>/host" leaves the app too.
    HREF = %r{\A(?:(?:https?|mailto|tel):|/(?![/\\]))[^[:cntrl:]]*\z}i

    # A heading inside the words becomes this one, to sit under the headings around it.
    def initialize(heading: "h3")
      super()
      @heading = heading
      self.tags = TAGS | [ heading ]
      self.attributes = %w[href]
    end

    def scrub(node)
      node.name = @heading if node.name == "h3"
      super
    end

    def allowed_node?(node)
      super && (node.name != "a" || HREF.match?(node["href"].to_s))
    end
  end

  # Not held to DEEPEST: a fact filled in as a link can nest published words one level deeper than their source.
  def self.empty?(html) = !visible?(Nokogiri::HTML5.fragment(html.to_s))

  def self.visible?(node) = node.text.match?(VISIBLE)

  def initialize(source, facts: PolicyFacts.current)
    @source = source.to_s
    @facts = facts
  end

  def to_html = sanitizer.serialize(finished)

  # The words alone, on one line.
  def to_text
    pieces = finished.xpath(".//text() | .//br")
    runs = pieces.slice_when { |one, other| block_around(one) != block_around(other) }
    runs.map { |run| run.map { |piece| piece.text? ? piece.content : " " }.join.squish }.compact_blank.join(" ")
  end

  def facts_used
    names = texts_in(written).flat_map { |text| text.content.scan(MARKER).flatten }
    @facts.slice(*names)
  end

  def unknown_markers
    (unknown_in_text + markers_in_links).map(&:squish).uniq
  end

  def blank? = !visible?(finished)

  private

  def sanitizer = @sanitizer ||= Rails::HTML5::SafeListSanitizer.new

  def written = @written ||= parse

  def finished
    @finished ||= parse.tap do |fragment|
      leave_out_unanswered(fragment)
      texts_in(fragment).each { |text| fill(text) }
      # Scrubs the nodes themselves: parsed again, a value inside a raw-text element would become markup.
      sanitizer.scrub(fragment, scrubber: Scrubber.new)
    end
  end

  def parse
    sanitizer.parse_fragment(@source).tap do |fragment|
      # Cleaning lifts the contents out of every tag it drops, which takes seconds when hundreds are nested.
      raise ArgumentError, "nested more than #{DEEPEST} levels deep" if deeper_than?(DEEPEST, fragment)

      fragment.css(REMOVED_WITH_CONTENTS).remove
      fragment.css(OTHER_HEADINGS).each { |heading| heading.name = "h3" }
    end
  end

  def deeper_than?(levels, node)
    node.element_children.any? { |child| levels.zero? || deeper_than?(levels - 1, child) }
  end

  def texts_in(fragment) = fragment.xpath(".//text()").to_a

  def block_around(text) = text.ancestors.find { |node| BLOCKS.include?(node.name) }

  def visible?(node) = self.class.visible?(node)

  def leave_out_unanswered(fragment)
    unanswered = texts_in(fragment).select do |text|
      text.content.scan(MARKER).flatten.any? { |name| @facts.key?(name) && @facts[name].blank? }
    end
    unanswered.each { |text| leave_out(block_around(text) || text) }
  end

  def leave_out(node)
    around = node.parent
    node.remove
    leave_out(around) if around&.element? && !visible?(around)
  end

  def fill(text)
    return unless text.content.match?(MARKER)

    linkable = text.ancestors.none? { |node| node.name == "a" }
    pieces = text.content.split(/(\{[^{}]+\})/).map { |piece| filled(piece, text.document, linkable) }
    text.replace(Nokogiri::XML::NodeSet.new(text.document, pieces))
  end

  def filled(piece, document, linkable)
    name = piece[/\A#{MARKER}\z/, 1]
    return document.create_text_node(piece) unless @facts.key?(name)

    value = @facts[name].to_s
    href = Operator.contact_href if linkable && name == "operator_contact" && value == Operator.contact
    href ? document.create_element("a", value, href: href) : document.create_text_node(value)
  end

  def unknown_in_text
    runs = texts_in(written).slice_when { |one, other| block_around(one) != block_around(other) }
    runs.flat_map { |run| run.map { |text| without_facts(text.content) }.join.scan(/\{[^{}]+\}/) }
  end

  # Leaves "{}" behind, so the braces either side of a fact never pair up.
  def without_facts(words) = words.gsub(MARKER) { |marker| @facts.key?($1) ? "{}" : marker }

  # Some editors write the braces of an address as %7B and %7D.
  def markers_in_links
    written.css("a[href]").flat_map { |link| link["href"].gsub(/%7b/i, "{").gsub(/%7d/i, "}").scan(/\{[^{}]+\}/) }
  end
end
