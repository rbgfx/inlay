# frozen_string_literal: true

module Inlay
  # An animation has either the frame rate `fps` or `delays`, the seconds that each frame stays.
  # `icons` marks a row of small images, which is enlarged like a single small image.
  # `size` is the size of a photo whose image is smaller than the file.
  # `frame_count` is the number of frames in a file of which only the first one is read.
  Normalized = Struct.new(:image, :svg, :png, :frames, :fps, :delays, :icons, :size, :frame_count, keyword_init: true) do
    def displayable? = !!(image || svg || png || frames)
  end

  module Normalizer
    module_function

    # The frames of a file take 2 GB of memory at this limit. Flipbook allows less by default.
    MAX_TOTAL_PIXELS = 500_000_000
    private_constant :MAX_TOTAL_PIXELS

    # A photo can come out smaller than its file, but not smaller than it is shown in the box.
    # With a box, or as a still image, a GIF file comes out as its first frame.
    def call(object, allow_path: false, seen: {}, box: nil, still: !box.nil?)
      raise Error, "recursive to_inlay result" if seen[object.object_id]

      converted = Adapters.convert(object)
      return Normalized.new(image: converted) if converted.is_a?(Tessel::Image)
      return from_value(converted, allow_path: allow_path, seen: seen) unless converted.nil?

      return from_value(object.to_inlay, allow_path: allow_path, seen: seen.merge(object.object_id => true)) if object.respond_to?(:to_inlay)
      return from_value(object, allow_path: allow_path, seen: seen) if object.is_a?(Hash)
      return from_path(object, box && reduction([object], box), still: still) if allow_path && path_value?(object)
      return from_list(object, box) if allow_path && object.is_a?(Array)

      Normalized.new
    end

    def terminal_image(normalized)
      return normalized.image if normalized.image
      return Tessel.decode(normalized.png, max_pixels: Inlay.config.max_source_pixels) if normalized.png.is_a?(String)
      if normalized.png.respond_to?(:call)
        value = normalized.png.call
        return value if value.is_a?(Tessel::Image)
        return Tessel.decode(value, max_pixels: Inlay.config.max_source_pixels) if value.is_a?(String)
        return call(value).image
      end
      return call(normalized.frames.first).image if normalized.frames&.any?

      nil
    end

    # Places the images side by side, and more than four in rows.
    # The space between them is 2% of the width, so that it stays visible after a reduction.
    def from_list(objects, box)
      divisor = reduction(objects, box) if box && objects.any?
      items = objects.map do |object|
        next Normalized.new if object.is_a?(Array)

        divisor ? from_path(object, divisor) : call(object, allow_path: true, still: true)
      end
      return Normalized.new unless items.any? && items.all?(&:displayable?)

      images = items.map { |item| terminal_image(item) }
      return Normalized.new unless images.all?

      sizes = items.zip(images).map { |item, image| item.size || [image.width, image.height] }
      columns = columns_for(sizes)
      widths, heights, gap = layout(images.map { |image| [image.width, image.height] }, columns)
      sheet = Tessel::Image.new(*sheet_size(widths, heights, gap))
      images.each_slice(columns).with_index do |row, y|
        top = heights.first(y).sum + gap * y
        row.each_with_index { |image, x| sheet.blit(image, widths.first(x).sum + gap * x, top, blend: :copy) }
      end
      Normalized.new(image: sheet, icons: sizes.flatten.max <= Sizer::ICON_SIZE, size: (sheet_size(*layout(sizes, columns)) if divisor))
    end
    private_class_method :from_list

    # The widths of the columns, the heights of the rows, and the space between them.
    def layout(sizes, columns)
      rows = sizes.each_slice(columns).to_a
      widths = rows.first.each_index.map { |column| rows.filter_map { |row| row[column]&.first }.max }
      [widths, rows.map { |row| row.map(&:last).max }, [widths.sum / 50, 2].max]
    end
    private_class_method :layout

    def sheet_size(widths, heights, gap) = [widths, heights].map { |sides| sides.sum + gap * (sides.length - 1) }
    private_class_method :sheet_size

    # The number of columns that shows the images largest in a terminal, which is about twice as wide as high.
    def columns_for(sizes)
      return sizes.length if sizes.length <= 4

      width, height = sizes.transpose.map { |sides| [sides.max, 1].max }
      (1..sizes.length).max_by { |columns| [2.0 / (columns * width), 1.0 / (sizes.length.ceildiv(columns) * height)].min }
    end
    private_class_method :columns_for

    def from_value(value, allow_path:, seen:)
      raise Error, "recursive to_inlay result" if seen[value.object_id]
      return Normalized.new(image: value) if value.is_a?(Tessel::Image)
      return from_path(value) if allow_path && path_value?(value)
      return Normalized.new unless value.is_a?(Hash)

      data = value.each_with_object({}) { |(key, item), result| result[key.to_sym] = item if key.respond_to?(:to_sym) }
      if data[:frames]
        frames = Array(data[:frames])
        raise ArgumentError, "frames must not be empty" if frames.empty?
        raise TypeError, "frames must contain Tessel::Image values" unless frames.all? { |frame| frame.is_a?(Tessel::Image) }
        if data[:delays]
          delays = Array(data[:delays])
          raise TypeError, "delays must be finite positive numbers, one for each frame" unless delays.length == frames.length && delays.all? { |delay| positive_number?(delay) }

          return Normalized.new(frames: frames, delays: delays)
        end
        raise TypeError, "fps must be a finite positive number" unless positive_number?(data[:fps])

        return Normalized.new(frames: frames, fps: data[:fps])
      end
      raise TypeError, "png must be bytes or a callable" if data[:png] && !data[:png].is_a?(String) && !data[:png].respond_to?(:call)
      raise TypeError, "svg must be a String" if data[:svg] && !data[:svg].is_a?(String)

      Normalized.new(svg: data[:svg], png: data[:png])
    end
    private_class_method :from_value

    def positive_number?(value)
      value.is_a?(Numeric) && value.respond_to?(:positive?) && value.positive? && value.to_f.finite?
    end
    private_class_method :positive_number?

    # How many times smaller photos can be read without being smaller than they are shown together in the box.
    # Returns nothing with other images, which are always read at full size.
    def reduction(paths, box)
      return unless Tessel.respond_to?(:size) && paths.all? { |path| path_value?(path) && File.binread(path, 3) == "\xFF\xD8\xFF".b }

      sizes = paths.map { |path| Tessel.size(path) }
      # A photo can be on its side, so this is enough for both directions.
      scales = sizes.map { |size| [size, size.reverse].map { |sides| box.zip(sides).map { |space, side| space.fdiv(side) }.min }.max }
      scale = [*scales, Math.sqrt(box.inject(:*).fdiv(sizes.sum { |size| size.inject(:*) }))].min
      [8, 4, 2].find { |divisor| divisor * scale <= 1 } || 1
    end
    private_class_method :reduction

    def from_path(value, divisor = nil, still: false)
      bytes = File.binread(value)
      return from_gif(value.to_s, still) if bytes.start_with?("GIF8")

      options = { max_pixels: Inlay.config.max_source_pixels }
      if divisor
        size = Tessel.size(value)
        options[:min_size] = size.map { |side| side.fdiv(divisor) }
      end
      image = Tessel.decode(bytes, **options)
      size = size.reverse if size && image.orientation > 4
      # Phones store many photos sideways.
      Normalized.new(image: image.respond_to?(:upright) ? image.upright : image, size: size)
    end
    private_class_method :from_path

    def from_gif(path, still)
      require "flipbook"
      limit = { max_pixels: Inlay.config.max_source_pixels }
      if still && Flipbook.respond_to?(:info)
        count = Flipbook.info(path, **limit)[:frames]
        return Normalized.new(image: Flipbook.each_frame(path, **limit).first, frame_count: count)
      end
      return call(Flipbook.read_animation(path, max_total_pixels: MAX_TOTAL_PIXELS, **limit)) if Flipbook.respond_to?(:read_animation)

      # Flipbook 0.4.1 and older do not report delays.
      Normalized.new(frames: Flipbook.read(path, **limit), fps: 10)
    rescue LoadError
      raise Error, "GIF files need Flipbook; run `gem install flipbook`"
    end
    private_class_method :from_gif

    # A file that is missing or has an unsupported format raises an error that names the problem.
    def path_value?(value)
      value.is_a?(Pathname) || (value.is_a?(String) && IMAGE_EXTENSIONS.include?(File.extname(value).downcase))
    end
    IMAGE_EXTENSIONS = %w[.png .ppm .pgm .pbm .pnm .bmp .gif .jpg .jpeg .webp].freeze
    private_class_method :path_value?
  end
end
