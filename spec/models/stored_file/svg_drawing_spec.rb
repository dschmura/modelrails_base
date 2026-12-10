require "rails_helper"

RSpec.describe StoredFile::SvgDrawing do
  def svg(inner = "", attributes: 'width="40" height="20"')
    %(<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" #{attributes}>#{inner}</svg>)
  end

  def plain_svg
    svg(%(<title>A blue square</title><desc>On a white page</desc><rect width="40" height="20" fill="blue"/>))
  end

  def drawn(source) = described_class.draw(StringIO.new(source))

  def refused_reason(source)
    drawn(source)
  rescue StoredFile::Cleaning::Refused => refusal
    refusal.reason
  end

  def pixels_of(cleaned) = Vips::Image.new_from_buffer(cleaned.bytes, "")

  describe ".draw" do
    it "draws a plain SVG to a PNG of its declared size" do
      cleaned = drawn(plain_svg)

      expect(cleaned).to have_attributes(content_type: "image/png", extension: "png", width: 40, height: 20)
      expect(pixels_of(cleaned).getpoint(5, 5)).to eq([ 0.0, 0.0, 255.0, 255.0 ])
    end

    it "fits a large drawing within the longest side" do
      cleaned = drawn(svg(attributes: 'width="8192" height="2048"'))

      expect([ cleaned.width, cleaned.height ]).to eq([ 4096, 1024 ])
    end

    it "keeps no text chunk in the PNG it draws" do
      cleaned = drawn(plain_svg)

      expect(StoredFile::Cleaning.metadata_free?(cleaned.bytes, "image/png")).to be true
    end

    it "leaves libvips refusing SVG everywhere else once it has drawn" do
      drawn(plain_svg)

      expect { Vips::Image.new_from_buffer(plain_svg, "") }.to raise_error(Vips::Error)
    end

    it "draws an svg root that names no namespace" do
      expect(drawn(%(<svg width="40" height="20"><rect width="40" height="20"/></svg>)).width).to eq(40)
    end

    it "draws the five entities XML itself defines" do
      cleaned = drawn(svg(%(<title>Salt &amp; pepper &lt;&gt; &quot;&apos;</title>)))

      expect(cleaned.width).to eq(40)
    end
  end

  describe "refusing what is not a plain SVG" do
    it "refuses a root that is not svg" do
      expect(refused_reason(%(<html xmlns="http://www.w3.org/1999/xhtml"><body/></html>))).to eq(:not_allowed)
    end

    it "refuses an SVG element that is not the root" do
      expect(refused_reason(%(<g xmlns="http://www.w3.org/2000/svg"><svg/></g>))).to eq(:not_allowed)
    end

    it "refuses an svg root outside the SVG namespace" do
      expect(refused_reason(%(<svg xmlns="http://www.w3.org/1999/xhtml" width="40" height="20"/>))).to eq(:not_allowed)
    end

    it "refuses a document that is not XML" do
      expect(refused_reason("not an image")).to eq(:not_allowed)
    end

    it "refuses a DOCTYPE" do
      source = %(<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">#{plain_svg})

      expect(refused_reason(source)).to eq(:not_allowed)
    end

    it "refuses an entity declared in a DOCTYPE" do
      source = %(<!DOCTYPE svg [<!ENTITY word "boom">]>#{svg('<title>&word;</title>')})

      expect(refused_reason(source)).to eq(:not_allowed)
    end

    it "refuses an entity XML does not define" do
      expect(refused_reason(svg("<title>&word;</title>"))).to eq(:not_allowed)
    end

    it "refuses a processing instruction" do
      expect(refused_reason(%(<?xml-stylesheet type="text/css" href="style.css"?>#{plain_svg}))).to eq(:not_allowed)
    end

    it "refuses SVGZ" do
      expect(refused_reason(ActiveSupport::Gzip.compress(plain_svg))).to eq(:not_allowed)
    end

    it "refuses a drawing libvips cannot draw" do
      expect(refused_reason(svg(attributes: 'width="0" height="0"'))).to eq(:not_cleaned)
    end
  end

  describe "refusing what is too large to draw" do
    def padded_to(bytesize)
      source = plain_svg
      source.sub("</svg>", "<!--#{'x' * (bytesize - source.bytesize - 7)}--></svg>")
    end

    def with_elements(count) = svg("<g/>" * (count - 1))

    it "draws an SVG of exactly the size limit" do
      expect(drawn(padded_to(StoredFiles.config.svg[:size])).width).to eq(40)
    end

    it "refuses an SVG over the size limit" do
      expect(refused_reason(padded_to(StoredFiles.config.svg[:size] + 1))).to eq(:too_large)
    end

    it "draws an SVG of exactly the element cap" do
      expect(drawn(with_elements(described_class::ELEMENT_CAP)).width).to eq(40)
    end

    it "refuses an SVG over the element cap" do
      expect(refused_reason(with_elements(described_class::ELEMENT_CAP + 1))).to eq(:too_large)
    end

    it "draws a declared size of exactly the pixel cap" do
      side = Math.sqrt(StoredFiles.config.image.pixels).to_i

      expect(drawn(svg(attributes: %(width="#{side}" height="#{side}"))).width).to eq(StoredFiles.config.image.longest_side)
    end

    it "refuses a declared size over the pixel cap" do
      side = Math.sqrt(StoredFiles.config.image.pixels).to_i

      expect(refused_reason(svg(attributes: %(width="#{side + 1}" height="#{side}")))).to eq(:too_large)
    end
  end

  describe ".suggested_alt" do
    def suggested(source) = described_class.suggested_alt(StringIO.new(source))

    it "joins the title and the description" do
      expect(suggested(plain_svg)).to eq("A blue square — On a white page")
    end

    it "suggests the title alone" do
      expect(suggested(svg("<title>A blue square</title>"))).to eq("A blue square")
    end

    it "suggests the description alone" do
      expect(suggested(svg("<desc>On a white page</desc>"))).to eq("On a white page")
    end

    it "squashes the whitespace" do
      expect(suggested(svg("<title>\n  A   blue\tsquare  </title><desc>  </desc>"))).to eq("A blue square")
    end

    it "reads only the drawing's own title, not a part's" do
      expect(suggested(svg("<g><title>A part</title></g>"))).to be_nil
    end

    it "suggests nothing when there is neither" do
      expect(suggested(svg)).to be_nil
    end

    it "refuses what drawing refuses" do
      expect { suggested(%(<!DOCTYPE svg>#{plain_svg})) }.to raise_error(StoredFile::Cleaning::Refused)
    end
  end

  describe "never fetching" do
    # A real listener, not WebMock: librsvg's own requests never pass through Ruby.
    def connections_while_drawing
      server = TCPServer.new("127.0.0.1", 0)
      outcome = refused_reason(yield("http://127.0.0.1:#{server.addr[1]}"))
      [ outcome, server.accept_nonblock(exception: false) == :wait_readable ? 0 : 1 ]
    ensure
      server&.close
    end

    def red_png_in(directory)
      path = File.join(directory, "red.png")
      Vips::Image.black(8, 8).new_from_image([ 255, 0, 0 ]).copy(interpretation: :srgb).write_to_file(path)
      path
    end

    it "refuses a remote image href without requesting it" do
      outcome, connections = connections_while_drawing { |host| svg(%(<image href="#{host}/red.png" width="40" height="20"/>)) }

      expect([ outcome, connections ]).to eq([ :not_allowed, 0 ])
    end

    it "refuses a remote xlink:href on a use without requesting it" do
      outcome, connections = connections_while_drawing { |host| svg(%(<use xlink:href="#{host}/shapes.svg#square"/>)) }

      expect([ outcome, connections ]).to eq([ :not_allowed, 0 ])
    end

    it "refuses a remote CSS url without requesting it" do
      outcome, connections = connections_while_drawing { |host| svg(%(<rect width="40" height="20" style="fill: URL( '#{host}/paint.svg#p' )"/>)) }

      expect([ outcome, connections ]).to eq([ :not_allowed, 0 ])
    end

    it "refuses a stylesheet import without requesting it" do
      outcome, connections = connections_while_drawing { |host| svg(%(<style>@import "#{host}/style.css";</style>)) }

      expect([ outcome, connections ]).to eq([ :not_allowed, 0 ])
    end

    it "refuses an escaped CSS url" do
      expect(refused_reason(svg(%(<style>rect { fill: u\\72l(http://127.0.0.1/p.svg#p) }</style>)))).to eq(:not_allowed)
    end

    it "refuses a local file href" do
      Dir.mktmpdir do |directory|
        expect(refused_reason(svg(%(<image href="file://#{red_png_in(directory)}" width="40" height="20"/>)))).to eq(:not_allowed)
      end
    end

    it "refuses a relative href" do
      expect(refused_reason(svg(%(<image href="red.png" width="40" height="20"/>)))).to eq(:not_allowed)
    end

    it "refuses a data URL href" do
      expect(refused_reason(svg(%(<image href="data:image/png;base64,iVBORw0KGgo=" width="40" height="20"/>)))).to eq(:not_allowed)
    end

    it "draws references within the document" do
      source = svg(%(<defs><linearGradient id="g"><stop offset="0" stop-color="blue"/></linearGradient><rect id="r" width="40" height="20"/></defs>) +
        %(<use href="#r" fill="url(#g)"/><use xlink:href="#r" style="fill: url('#g')"/>))

      expect(pixels_of(drawn(source)).getpoint(5, 5)).to eq([ 0.0, 0.0, 255.0, 255.0 ])
    end
  end
end
