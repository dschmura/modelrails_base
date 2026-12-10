class StoredFile < ApplicationRecord
  # Checks an uploaded SVG as XML and draws it to a PNG, so no vector is ever kept. See /docs/developer/stored-files.
  module SvgDrawing
    Cleaned = StoredFile::Cleaning::Cleaned
    Refused = StoredFile::Cleaning::Refused
    LOADER = "VipsForeignLoadSvgBuffer"
    OPENING = Mutex.new
    SVG_NAMESPACES = [ nil, "http://www.w3.org/2000/svg" ].freeze
    GZIP = "\x1F\x8B".b.freeze
    # Strict, with no network, no DTD loading and no entity expansion: a parse error is a refusal, never recovered.
    PARSING = Nokogiri::XML::ParseOptions::STRICT | Nokogiri::XML::ParseOptions::NONET
    # A detailed illustration runs to a few thousand elements; 1 MB of empty groups would be 250,000 for librsvg to walk.
    ELEMENT_CAP = 20_000
    # A CSS url() not to a #fragment, any @import, and any escape, which could spell either.
    CSS_REFERENCE = /url\s*\(\s*(?!['"]?#)|@import|\\/i

    module_function

    def draw(io)
      source, = checked(io)
      opened { drawn(source) }
    rescue Vips::Error
      raise Refused.new(:not_cleaned)
    end

    # Only a suggestion for the person adding the file: nothing here writes an alt.
    def suggested_alt(io)
      _, document = checked(io)
      parts = %w[title desc].filter_map { |name| document.root.elements.find { it.name == name }&.text&.squish.presence }
      parts.join(" — ").presence
    end

    # Undefined entities fail the strict parse, and declared ones need the DOCTYPE that is refused.
    def checked(io)
      limit = StoredFiles.config.svg[:size]
      source = io.read(limit + 1).to_s
      raise Refused.new(:too_large) if source.bytesize > limit
      raise Refused.new(:not_allowed) if source.b.start_with?(GZIP)

      document = Nokogiri::XML(source, nil, nil, PARSING)
      root = document.root
      raise Refused.new(:not_allowed) unless root&.name == "svg" && SVG_NAMESPACES.include?(root.namespace&.href)
      raise Refused.new(:not_allowed) if document.internal_subset || document.xpath("//processing-instruction()").any?
      raise Refused.new(:not_allowed) if external_reference?(document)
      raise Refused.new(:too_large) if document.xpath("count(//*)") > ELEMENT_CAP

      [ source, document ]
    rescue Nokogiri::XML::SyntaxError
      raise Refused.new(:not_allowed)
    end

    # librsvg with no base address loads nothing outside the document today; refusing every such reference keeps that ours.
    def external_reference?(document)
      document.xpath("//@*").any? { |attribute| (attribute.name == "href" && !attribute.value.start_with?("#")) || attribute.value.match?(CSS_REFERENCE) } ||
        document.xpath("//*[local-name() = 'style']").any? { it.text.match?(CSS_REFERENCE) }
    end

    # Rails blocks libvips's untrusted loaders, SVG among them: only the buffer loader opens, only while a checked SVG draws.
    def opened
      OPENING.synchronize do
        Vips.block(LOADER, false)
        yield
      ensure
        Vips.block(LOADER, true)
      end
    end

    # The declared size, as librsvg reads it from the header, is held to the pixel cap before a pixel is drawn.
    def drawn(source)
      header = Vips::Image.svgload_buffer(source)
      raise Refused.new(:too_large) if header.width * header.height > StoredFiles.config.image.pixels

      side = StoredFiles.config.image.longest_side
      image = Vips::Image.svgload_buffer(source, scale: [ 1.0, side.to_f / [ header.width, header.height ].max ].min)
      bytes = image.write_to_buffer(".png", strip: true)
      Cleaned.new(bytes:, content_type: "image/png", extension: "png", width: image.width, height: image.height)
    end

    private_class_method :checked, :external_reference?, :opened, :drawn
  end
end
