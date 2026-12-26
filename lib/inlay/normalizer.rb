# frozen_string_literal: true

module Inlay
  # An animation has either the frame rate `fps` or `delays`, the seconds that each frame stays.
  # `icons` marks a row of small images, which is enlarged like a single small image.
  # `size` is the size of a photo whose image is smaller than the file.
  Normalized = Struct.new(:image, :svg, :png, :frames, :fps, :delays, :icons, :size, keyword_init: true) do
    def displayable? = !!(image || svg || png || frames)
  end

  module Normalizer
    module_function

    # A photo can come out smaller than its file, but not smaller than it is shown in the box.
    def call(object, allow_path: false, seen: {}, box: nil)
      raise Error, "recursive to_inlay result" if seen[object.object_id]

      converted = Adapters.convert(object)
      return Normalized.new(image: converted) if converted.is_a?(Tessel::Image)
      return from_value(converted, allow_path: allow_path, seen: seen) unless converted.nil?

      return from_value(object.to_inlay, allow_path: allow_path, seen: seen.merge(object.object_id => true)) if object.respond_to?(:to_inlay)
      return from_value(object, allow_path: allow_path, seen: seen) if object.is_a?(Hash)
      return from_path(object, box) if allow_path && path_value?(object)
      return from_list(object) if allow_path && object.is_a?(Array)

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
    def from_list(objects)
      items = objects.map { |object| object.is_a?(Array) ? Normalized.new : call(object, allow_path: true) }
      return Normalized.new unless items.any? && items.all?(&:displayable?)

      images = items.map { |item| terminal_image(item) }
      return Normalized.new unless images.all?

      rows = images.each_slice(columns_for(images)).to_a
      widths = rows.first.each_index.map { |column| rows.filter_map { |row| row[column]&.width }.max }
      heights = rows.map { |row| row.map(&:height).max }
      gap = [widths.sum / 50, 2].max
      sheet = Tessel::Image.new(widths.sum + gap * (widths.length - 1), heights.sum + gap * (heights.length - 1))
      rows.each_with_index do |row, y|
        top = heights.first(y).sum + gap * y
        row.each_with_index { |image, x| sheet.blit(image, widths.first(x).sum + gap * x, top, blend: :copy) }
      end
      Normalized.new(image: sheet, icons: images.all? { |image| image.width <= Sizer::ICON_SIZE && image.height <= Sizer::ICON_SIZE })
    end
    private_class_method :from_list

    # The number of columns that shows the images largest in a terminal, which is about twice as wide as high.
    def columns_for(images)
      return images.length if images.length <= 4

      width = [images.map(&:width).max, 1].max
      height = [images.map(&:height).max, 1].max
      (1..images.length).max_by { |columns| [2.0 / (columns * width), 1.0 / (images.length.ceildiv(columns) * height)].min }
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

    def from_path(value, box = nil)
      bytes = File.binread(value)
      return from_gif(value.to_s) if bytes.start_with?("GIF8")

      options = { max_pixels: Inlay.config.max_source_pixels }
      if box && bytes.start_with?("\xFF\xD8\xFF".b) && Tessel.respond_to?(:size)
        size = Tessel.size(value)
        # The photo can be on its side, so this is enough for both directions.
        scale = [size, size.reverse].map { |sides| box.zip(sides).map { |space, side| space.fdiv(side) }.min }.max
        options[:min_size] = size.map { |side| side * scale }
      end
      image = Tessel.decode(bytes, **options)
      size = size.reverse if size && image.orientation > 4
      # Phones store many photos sideways.
      Normalized.new(image: image.respond_to?(:upright) ? image.upright : image, size: size)
    end
    private_class_method :from_path

    def from_gif(path)
      require "flipbook"
      limit = { max_pixels: Inlay.config.max_source_pixels }
      return call(Flipbook.read_animation(path, **limit)) if Flipbook.respond_to?(:read_animation)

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
    IMAGE_EXTENSIONS = %w[.png .ppm .pnm .bmp .gif .jpg .jpeg .webp].freeze
    private_class_method :path_value?
  end
end
