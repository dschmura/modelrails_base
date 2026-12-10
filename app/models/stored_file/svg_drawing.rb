class StoredFile < ApplicationRecord
  # Checks an uploaded SVG as XML and draws it to a PNG, so no vector is ever kept. See /docs/developer/stored-files.
  module SvgDrawing
    Cleaned = StoredFile::Cleaning::Cleaned
    Refused = StoredFile::Cleaning::Refused
    LOADER = "VipsForeignLoadSvgBuffer"
    OPENING = Mutex.new

    module_function

    def draw(io)
      source = io.read
      opened do
        header = Vips::Image.svgload_buffer(source)
        side = StoredFiles.config.image.longest_side
        scale = [ 1.0, side.to_f / [ header.width, header.height ].max ].min
        drawn(Vips::Image.svgload_buffer(source, scale:))
      end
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

    def drawn(image)
      bytes = image.write_to_buffer(".png", strip: true)
      Cleaned.new(bytes:, content_type: "image/png", extension: "png", width: image.width, height: image.height)
    end

    private_class_method :opened, :drawn
  end
end
