# frozen_string_literal: true

module Inlay
  module Sizer
    module_function

    def fit(image, width: nil, height: nil, scale: :auto, columns: nil, rows: nil, protocol: :blocks, env: ENV)
      raise TypeError, "expected a Tessel::Image" unless image.is_a?(Tessel::Image)
      raise ArgumentError, "unknown scale mode: #{scale}" unless %i[auto fit pixel none].include?(scale)
      return image if image.width.zero? || image.height.zero?

      terminal = Termvas::Terminal.new(input: $stdout, alt_screen: false, env: env)
      terminal_columns, terminal_rows = terminal.size
      columns ||= terminal_columns
      # The summary and the next prompt take a line each, which would scroll the top of a taller image away.
      rows ||= [terminal_rows - 2, 1].max
      block_pixels = protocol.to_sym == :blocks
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
      pixel_scale = scale == :pixel || (scale == :auto && image.width <= 32 && image.height <= 32)
      max_factor = [width / [image.width, 1].max, height / [image.height, 1].max].min
      if pixel_scale && max_factor > 1
        return image.scale_nearest(image.width * max_factor, image.height * max_factor)
      end
      return image if image.width <= width && image.height <= height

      factor = [width.to_f / image.width, height.to_f / image.height, 1.0].min
      resize_area(image, [(image.width * factor).floor, 1].max, [(image.height * factor).floor, 1].max)
    end

    def resize_area(image, width, height)
      # The faster path can round an exact half to the other neighbor, so smaller images keep the output they had.
      if image.width * image.height > Inlay.config.max_pixels && (output = resize_opaque(image, width, height))
        return Tessel::Image.from_rgba(width, height, output)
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

    # Adds whole rows of a large image as integers that hold a channel of each pixel in 32 bits.
    # Returns nil for an image with transparent pixels, whose colors need a weight per pixel.
    def resize_opaque(image, width, height)
      return if image.height >= 1 << 24

      bytes = image.bytes
      stride = image.width * 4
      mask = ("000000ff" * image.width).to_i(16)
      area = image.width * image.height
      columns = whole_spans(image.width, width)
      output = String.new(capacity: width * height * 4, encoding: Encoding::BINARY)
      whole_spans(image.height, height).each do |rows|
        red_row = green_row = blue_row = 0
        rows.each do |source_y, weight|
          row = bytes.byteslice(source_y * stride, stride).unpack1("H*").to_i(16)
          return unless row & mask == mask

          red_row += (row >> 24 & mask) * weight
          green_row += (row >> 16 & mask) * weight
          blue_row += (row >> 8 & mask) * weight
        end
        reds, greens, blues = [red_row, green_row, blue_row].map { |sum| [sum.to_s(16).rjust(stride * 2, "0")].pack("H*").unpack("N*") }
        columns.each do |column|
          red = green = blue = 0
          column.each do |source_x, weight|
            red += reds[source_x] * weight
            green += greens[source_x] * weight
            blue += blues[source_x] * weight
          end
          output << red.fdiv(area).round << green.fdiv(area).round << blue.fdiv(area).round << 255
        end
      end
      output
    end
    private_class_method :resize_opaque

    # Source positions and their overlap with each target position along one axis.
    def spans(source, target)
      Array.new(target) do |position|
        first = position * source.to_f / target
        last = (position + 1) * source.to_f / target
        (first.floor...last.ceil).map { |index| [index, [last, index + 1].min - [first, index].max] }
      end
    end
    private_class_method :spans

    def whole_spans(source, target)
      spans(source, target).map { |span| span.map { |index, weight| [index, (weight * target).round] } }
    end
    private_class_method :whole_spans
  end
end
