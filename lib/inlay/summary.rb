# frozen_string_literal: true

module Inlay
  # Replaces the default inspection, which lists every pixel of an image inside an array or object.
  module ImageInspection
    # The gems of the other image classes can be loaded at any time, so the prompts call this before each result.
    def self.install
      [Tessel::Image, *Adapters.optional_classes].each { |klass| klass.include(self) if klass.method_defined?(:width) }
    end

    def inspect = Summary.call(self, Normalized.new(image: self))
  end

  module Summary
    module_function

    def call(object, normalized)
      image = normalized.image || (normalized.frames&.first if normalized.frames)
      dimensions = image ? " #{(normalized.size || [image.width, image.height]).join("x")}" : ""
      name = case object
      when Tessel::Image then "Tessel::Image"
      else object.class.name || object.class.to_s
      end
      name = "#{name} #{File.basename(object).inspect}" if image && (object.is_a?(String) || object.is_a?(Pathname))
      count = normalized.frame_count || normalized.frames&.length
      "#<#{name}#{dimensions}#{" frames=#{count}" if count}>"
    end
  end
end
