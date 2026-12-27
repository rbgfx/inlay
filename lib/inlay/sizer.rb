# frozen_string_literal: true

module Inlay
  module Sizer
    # The largest side of an image that is enlarged automatically.
    ICON_SIZE = 32

    module_function

    def fit(image, width: nil, height: nil, scale: :auto, columns: nil, rows: nil, protocol: :blocks, env: ENV)
      raise TypeError, "expected a Tessel::Image" unless image.is_a?(Tessel::Image)
      raise ArgumentError, "unknown scale mode: #{scale}; use auto, fit, pixel, or none" unless %i[auto fit pixel none].include?(scale)
      return image if image.width.zero? || image.height.zero?

      width, height = space(width: width, height: height, columns: columns, rows: rows, protocol: protocol, env: env)
      # Two pixels of quadrants take the place of one square pixel.
      detail = protocol.to_sym == :quadrants ? 2 : 1
      pixel_scale = scale == :pixel || (scale == :auto && image.width <= ICON_SIZE && image.height <= ICON_SIZE)
      max_factor = [width / [image.width, 1].max, height / [image.height, 1].max].min
      if pixel_scale && max_factor > 1
        return image.scale_nearest(image.width * max_factor * detail, image.height * max_factor)
      end
      if image.width <= width && image.height <= height
        return detail == 1 ? image : image.scale_nearest(image.width * detail, image.height)
      end

      factor = [width.to_f / image.width, height.to_f / image.height, 1.0].min
      width, height = [image.width, image.height].map { |side| [(side * factor).floor, 1].max }
      smooth = resize_area(image, [width * detail, image.width].min, height)
      smooth.width == width * detail ? smooth : smooth.scale_nearest(width * detail, height)
    end

    # The width and the height in pixels that an image can take.
    def space(width: nil, height: nil, columns: nil, rows: nil, protocol: :blocks, env: ENV)
      terminal = Termvas::Terminal.new(input: $stdout, alt_screen: false, env: env)
      terminal_columns, terminal_rows = terminal.size
      columns ||= terminal_columns
      # The summary and the next prompt take a line each, which would scroll the top of a taller image away.
      rows ||= [terminal_rows - 2, 1].max
      block_pixels = %i[quadrants blocks].include?(protocol.to_sym)
      cell_width, cell_height = terminal.cell_size
      available_width = columns * (block_pixels ? 1 : cell_width)
      available_height = [rows, Inlay.config.max_rows].min * (block_pixels ? 2 : cell_height)
      if available_width * available_height > Inlay.config.max_pixels
        factor = Math.sqrt(Inlay.config.max_pixels.to_f / (available_width * available_height))
        available_width = [(available_width * factor).floor, 1].max
        available_height = [(available_height * factor).floor, 1].max
      end
      width = [Integer(width || available_width), available_width].min
      height = [Integer(height || available_height), available_height].min
      raise ArgumentError, "display dimensions must be positive" unless width.positive? && height.positive?

      [width, height]
    end

    def resize_area(image, width, height)
      # Termvas 0.3.1 and older have no area scaler.
      if Termvas::Scaler.respond_to?(:area)
        return Tessel::Image.from_rgba(width, height, Termvas::Scaler.area(image.bytes, image.width, image.height, width, height).first)
      end

      bytes = image.bytes
      columns = spans(image.width, width).map { |span| span.map { |source_x, weight| [source_x * 4, weight] } }
      output = String.new(capacity: width * height * 4, encoding: Encoding::BINARY)
      spans(image.height, height).each do |rows|
        columns.each do |column|
          alpha = red = green = blue = area = 0.0
          rows.each do |source_y, weight_y|
            row = source_y * image.width * 4
            column.each do |source_x, weight_x|
              weight = weight_y * weight_x
              pixel = row + source_x
              a = bytes.getbyte(pixel + 3)
              area += weight
              next if a.zero?

              alpha += a * weight
              red += bytes.getbyte(pixel) * a * weight
              green += bytes.getbyte(pixel + 1) * a * weight
              blue += bytes.getbyte(pixel + 2) * a * weight
            end
          end
          if alpha.zero?
            output << 0 << 0 << 0 << 0
          else
            output << (red / alpha).round << (green / alpha).round << (blue / alpha).round << (alpha / area).round
          end
        end
      end
      Tessel::Image.from_rgba(width, height, output)
    end
    private_class_method :resize_area

    # Source positions and their overlap with each target position along one axis.
    def spans(source, target)
      Array.new(target) do |position|
        first = position * source.to_f / target
        last = (position + 1) * source.to_f / target
        (first.floor...last.ceil).map { |index| [index, [last, index + 1].min - [first, index].max] }
      end
    end
    private_class_method :spans
  end
end
