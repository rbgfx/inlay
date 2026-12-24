# frozen_string_literal: true

module Inlay
  # Replaces the default inspection, which lists every pixel byte of an image inside an array or object.
  module ImageInspection
    def inspect = Summary.call(self, Normalized.new(image: self))
  end

  module Summary
    module_function

    def call(object, normalized)
      image = normalized.image || (normalized.frames&.first if normalized.frames)
      dimensions = image ? " #{image.width}x#{image.height}" : ""
      name = case object
      when Tessel::Image then "Tessel::Image"
      else object.class.name || object.class.to_s
      end
      name = "#{name} #{File.basename(object).inspect}" if image && (object.is_a?(String) || object.is_a?(Pathname))
      frames = normalized.frames ? " frames=#{normalized.frames.length}" : ""
      "#<#{name}#{dimensions}#{frames}>"
    end
  end
end
