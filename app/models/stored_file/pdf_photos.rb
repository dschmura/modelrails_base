class StoredFile < ApplicationRecord
  # Blanks what the photos in a PDF qpdf wrote say about themselves. No picture is decoded or encoded, so each looks as it did.
  # See /docs/developer/files-pdfs.
  class PdfPhotos
    JPEG = %w[/DCTDecode /DCT].freeze
    JPEG_2000 = "/JPXDecode"
    FLATE = %w[/FlateDecode /Fl].freeze
    # More than any writer uses, and each is a call inside the last.
    FILTERS = 8
    # What one wrapped photo may always unpack to. A larger one may too, to half as much again as it takes up in the PDF.
    PHOTO_BYTES = 16 * 1024**2
    # A JPEG hardly shrinks when it is wrapped, so a PDF's photos unwrap to little more than the PDF, whatever its size.
    SPARE_BYTES = 16 * 1024**2
    # A JPEG has ten to thirty, so this is some 20,000 photos in one PDF.
    SEGMENTS = 500_000
    DEADLINE = 10
    SLICE = 64 * 1024
    # Where a stream's bytes start: qpdf writes each object's number, then its dictionary, on lines of their own.
    OBJECT_OR_STREAM = /^(?:(\d+) 0 obj|stream)\n/n
    START_OF_IMAGE = "\xFF\xD8".b.freeze
    END_OF_IMAGE = 0xD9
    # Skips the escapes and restarts that are part of a picture's own data.
    JPEG_MARKER = /\xFF[\x01-\xCF\xD8-\xFE]/n
    JPEG_MARKERS_ALONE = [ 0x01, 0xD8 ].freeze
    # An application's segment, 0xE0 to 0xEF, or a comment.
    JPEG_DETAILS = [ *0xE0..0xEF, 0xFE ].freeze
    # The ones that say how to draw the picture.
    JPEG_KEPT = { 0xE0 => "JFIF\0".b, 0xE2 => "ICC_PROFILE\0".b, 0xEE => "Adobe".b }.freeze
    JPEG_2000_CODESTREAM = "\xFF\x4F".b.freeze
    # Boxes that only hold others, so their insides are read as if they stood alone.
    JPEG_2000_HOLDERS = %w[jp2h jpch jplh].freeze
    JPEG_2000_KEPT = [ "jP  ", "ftyp", "rreq", "ihdr", "bpcc", "colr", "pclr", "cmap", "cdef", "res ", "cgrp", "opct", "creg", "ftbl", "jp2c" ].freeze

    # Blanks them in the PDF's bytes and, where a wrapped photo changes, in its JSON.
    def self.blank!(pdf, objects) = new(pdf, objects).blank!

    # Measured against the PDF as it came, since what was dropped from it can have been most of its size.
    def self.blank?(pdf, objects, size_before:) = new(pdf, objects, size_before).blank?

    def initialize(pdf, objects, size = pdf.bytesize)
      @pdf = pdf
      @objects = objects
      @room = size + SPARE_BYTES
      @segments = 0
      @gives_up_at = now + DEADLINE
    end

    # Written only once every photo is read: Ruby copies the whole PDF for a write that follows a read of a part of it.
    def blank!
      changes = []
      each_photo do |object, start, length, filters, photo|
        details = details_in(photo, filters.last)
        next if details.empty?
        next changes.concat(details.map { |from, size, name| [ start + from, size, name ] }) if filters.one?

        write(photo, details)
        changes << wrapped_again(object, photo, filters, start, length)
      end
      write(@pdf, changes.compact)
    end

    def blank?
      each_photo { |_object, _start, _length, filters, photo| return false if details_in(photo, filters.last).any? }
      true
    end

    private

    def each_photo
      photos = @objects.select { |_key, object| photo?(object) }
      return if photos.empty?

      spans = stream_spans
      photos.each do |key, object|
        in_time!
        filters = short_list(object, "/Filter")
        start, length = spans.fetch(key[/\d+/])
        yield object, start, length, filters, filters.one? ? @pdf.byteslice(start, length) : unwrapped(object, start, length, filters[...-1])
      end
    end

    def photo?(object)
      in_time!
      filter = resolved(list(object, "/Filter").last)
      filter == JPEG_2000 || JPEG.include?(filter)
    end

    def list(object, key) = Array.wrap(resolved(object.dig("stream", "dict", key)))

    # Many photos can share one long list, so its length is checked before it is read.
    def short_list(object, key) = list(object, key).then { it.size > FILTERS ? refuse : it.map { |value| resolved(value) } }

    def resolved(value) = value.is_a?(String) && @objects.key?("obj:#{value}") ? @objects.dig("obj:#{value}", "value") : value

    # Each stream's first byte and length, by its object's number. Jumps over every stream, so nothing inside one is read.
    def stream_spans
      spans, number, dictionary, position = {}, nil, 0, 0
      while (match = @pdf.match(OBJECT_OR_STREAM, position))
        in_time!
        position = match.end(0)
        if match[1]
          number, dictionary = match[1], position
        else
          length = length_in(@pdf.byteslice(dictionary...match.begin(0)), position)
          spans[number] = [ position, length ]
          position += length
        end
      end
      spans
    end

    # A dictionary can hold another /Length further in, so the one that ends where the stream does is taken.
    def length_in(dictionary, start)
      position = 0
      while (match = dictionary.match(%r{/Length (\d{1,10})\b}n, position))
        in_time!
        length = match[1].to_i
        return length if @pdf.byteslice(start + length, 10)&.match?(/\A\n?endstream/n)

        position = match.end(0)
      end
      refuse
    end

    # Each filter is undone a slice at a time, so what a small PDF unpacks to is counted before it is held.
    def unwrapped(object, start, length, wrappings)
      refuse if short_list(object, "/DecodeParms").any? { it.is_a?(Hash) && resolved(it["/Predictor"]).to_i > 1 }

      most = [ PHOTO_BYTES, length * 3 / 2 ].max
      slices = Enumerator.new { |out| (start...start + length).step(SLICE) { |from| out << @pdf.byteslice(from, [ SLICE, start + length - from ].min) } }
      wrappings.reduce(slices) { |wrapped, filter| held_to(most, unwrapping(wrapped, filter)) }.each_with_object("".b) do |slice, photo|
        @room -= slice.bytesize
        refuse if @room.negative?
        photo << slice
      end
    end

    def unwrapping(slices, filter)
      case filter
      when *FLATE then inflated(slices)
      when "/ASCIIHexDecode", "/AHx" then from_hex(slices)
      when "/ASCII85Decode", "/A85" then from_ascii85(slices)
      else refuse
      end
    end

    def held_to(most, slices)
      Enumerator.new do |out|
        slices.each do |slice|
          in_time!
          most -= slice.bytesize
          refuse if most.negative?
          out << slice
        end
      end
    end

    # A damaged stream, or one with a wrong checksum, gives all that comes before the damage, which is what a reader draws.
    def inflated(slices)
      Enumerator.new do |out|
        inflater, given = Zlib::Inflate.new, 0
        begin
          slices.each { |slice| carrying_on { inflater.inflate(slice) { |plain| (given += plain.bytesize) && out << plain } } }
        rescue Zlib::Error
          nil
        end
        # Bytes after the compressed ones come back here too, and are no part of the photo.
        out << inflater.flush_next_out.byteslice(0, inflater.total_out - given)
      ensure
        inflater.close
      end
    end

    # Ruby raises this when another thread breaks in partway through a slice. Nothing is lost, and the next call goes on from there.
    def carrying_on
      yield
    rescue Zlib::BufError
      nil
    end

    def from_hex(slices)
      Enumerator.new do |out|
        left = "".b
        slices_before(slices, ">") do |slice|
          left << slice.delete("^0-9A-Fa-f")
          out << [ left.slice!(0, left.bytesize / 2 * 2) ].pack("H*")
        end
        out << [ left ].pack("H*")
      end
    end

    def from_ascii85(slices)
      Enumerator.new do |out|
        left = "".b
        slices_before(slices, "~") do |slice|
          left << slice.delete("^!-uz").gsub("z", "!!!!!")
          out << ascii85_bytes(left.slice!(0, left.bytesize / 5 * 5))
        end
        out << ascii85_bytes(left.ljust(5, "u")).byteslice(0, left.bytesize - 1) if left.bytesize > 1
      end
    end

    # Five digits, each a byte from 33 up, are one number of four bytes.
    def ascii85_bytes(digits)
      numbers = digits.each_byte.each_slice(5).map { |a, b, c, d, e| ((((((((a * 85) + b) * 85) + c) * 85) + d) * 85) + e - 1_743_128_013) & 0xFFFFFFFF }
      numbers.pack("N*")
    end

    def slices_before(slices, ending)
      slices.each do |slice|
        plain, ended = slice.partition(ending)
        yield plain
        break unless ended.empty?
      end
    end

    # Deflated again if it was, so a PDF stays about as small as it came. It goes where it was when it fits, or else in the JSON.
    def wrapped_again(object, photo, filters, start, length)
      deflates = filters.intersect?(FLATE)
      bytes = deflates ? deflated(photo) : photo
      parameters = short_list(object, "/DecodeParms")[filters.size - 1]
      dictionary = object["stream"]["dict"].except("/DecodeParms").merge("/Filter" => [ *(FLATE.first if deflates), filters.last ])
      dictionary["/DecodeParms"] = [ *([ nil ] if deflates), parameters ] if parameters
      # Zeros after a JPEG 2000 photo would read as another box.
      fits = bytes.bytesize <= length && (deflates || filters.last != JPEG_2000)
      object["stream"] = fits ? { "dict" => dictionary } : { "data" => [ bytes ].pack("m0"), "dict" => dictionary.except("/Length") }
      [ start, length, bytes ] if fits
    end

    # At the usual level and in slices, since some bytes take the highest one minutes.
    def deflated(photo)
      deflater = Zlib::Deflate.new
      (0...photo.bytesize).step(SLICE) do |from|
        in_time!
        carrying_on { deflater << photo.byteslice(from, SLICE) }
      end
      deflater.finish
    ensure
      deflater.close
    end

    # What a photo says about itself and isn't blank already: where each part starts, its size, and what to write before zeros.
    def details_in(photo, filter)
      details = []
      walk = filter == JPEG_2000 ? :each_jpeg_2000_detail : :each_jpeg_detail
      send(walk, photo) do |from, size, name = "".b|
        size = [ size, photo.bytesize - from ].min
        details << [ from, size, name ] if size.positive? && !blank_at?(photo, from, size, name)
      end
      details
    end

    def blank_at?(photo, from, size, name) = photo.byteslice(from, name.bytesize) == name && photo.byteslice(from + name.bytesize, size).count("\0") >= size - name.bytesize

    def write(bytes, changes)
      changes.each do |from, size, name|
        in_time!
        bytes.bytesplice(from, size, name.ljust(size, "\0"))
      end
    end

    def each_jpeg_detail(photo)
      position = photo.byteindex(START_OF_IMAGE)
      return unless position

      yield 0, position
      while (position = photo.byteindex(JPEG_MARKER, position))
        count_segment!
        marker = photo.getbyte(position + 1)
        # A phone puts a second photo, with details of its own, after the first one ends.
        return yield(position + 2, photo.bytesize) if marker == END_OF_IMAGE

        position += 2
        next if JPEG_MARKERS_ALONE.include?(marker)

        length = photo.byteslice(position, 2).unpack1("n").to_i
        yield position + 2, length - 2 if JPEG_DETAILS.include?(marker) && !kept?(photo, marker, position + 2)
        position += length
      end
    end

    def kept?(photo, marker, start) = JPEG_KEPT[marker]&.then { photo.byteslice(start, it.bytesize) == it }

    # A run of boxes, each its length and type first. A box of type "free" is empty space, which every reader skips.
    def each_jpeg_2000_detail(photo)
      return if photo.start_with?(JPEG_2000_CODESTREAM)

      position = 0
      while position < photo.bytesize
        count_segment!
        length, type = photo.byteslice(position, 8).unpack("Na4")
        header = length == 1 ? 16 : 8
        length = photo.byteslice(position + 8, 8).unpack1("Q>").to_i if length == 1
        length = photo.bytesize - position if length&.zero?
        return yield(position, photo.bytesize) if length.nil? || length < header

        kept = JPEG_2000_KEPT.include?(type) || JPEG_2000_HOLDERS.include?(type)
        yield position + 4, length - 4, "free".b + photo.byteslice(position + 8, header - 8).to_s unless kept
        position += JPEG_2000_HOLDERS.include?(type) ? header : length
      end
    end

    def count_segment!
      @segments += 1
      refuse if @segments > SEGMENTS
      in_time!
    end

    def in_time! = (refuse if now > @gives_up_at)

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    def refuse = raise(PdfCleaning::Refused.new(:not_cleaned))
  end
end
