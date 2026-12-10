require "rails_helper"

RSpec.describe StoredFile::SvgDrawing do
  def svg(inner = "", attributes: 'width="40" height="20"')
    %(<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" #{attributes}>#{inner}</svg>)
  end

  def plain_svg
    svg(%(<title>A blue square</title><desc>On a white page</desc><rect width="40" height="20" fill="blue"/>))
  end

  def drawn(source) = described_class.draw(StringIO.new(source))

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
  end
end
