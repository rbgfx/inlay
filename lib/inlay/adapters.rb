# frozen_string_literal: true

module Inlay
  module Adapters
    # Results of optional gems by class name, because Inlay does not load those gems.
    OPTIONAL = {
      "RBGL::Engine::Framebuffer" => ->(buffer) { Tessel::Image.from_rgba(buffer.width, buffer.height, buffer.to_rgba_bytes) },
      "RBGL::Engine::Texture" => lambda do |texture|
        bytes = texture.data.flat_map { |color| [color.r, color.g, color.b, color.a] }.pack("C*")
        Tessel::Image.from_rgba(texture.width, texture.height, bytes)
      end,
      "Inkplot::Chart" => lambda do |chart|
        # An image saves encoding and decoding the chart as PNG.
        chart.respond_to?(:to_image) ? chart.to_inlay.merge(png: -> { chart.to_image }) : chart.to_inlay
      end,
      "Gesso::Sketch" => ->(sketch) { sketch.canvas },
      "Retouch::Pipeline" => ->(pipeline) { pipeline.to_image },
      "Flipbook::Animation" => ->(animation) { { frames: animation.frames, delays: animation.delays } },
      "Glaze::Definition" => lambda do |definition|
        { png: lambda do
          Glaze::Runners::CPU.new(definition).render(width: 480, height: 270)
        rescue StandardError => error
          # Prompts and notebooks hide the errors of a display, but a shader with a mistake needs its message.
          warn "glaze: #{error.message}"
        end }
      end
    }.freeze
    private_constant :OPTIONAL

    @adapters = {}

    module_function

    def register(klass, adapter)
      raise TypeError, "adapter key must be a Class or Module" unless klass.is_a?(Module)

      @adapters[klass] = adapter
    end

    def convert(object)
      pair = @adapters.find { |klass, _| object.is_a?(klass) }
      return pair.last.call(object) if pair
      return object if object.is_a?(Tessel::Image)

      OPTIONAL.each { |name, adapter| return adapter.call(object) if Object.const_defined?(name) && object.is_a?(Object.const_get(name)) }
      nil
    end

    # The classes of optional gems that are loaded now.
    def optional_classes
      OPTIONAL.keys.filter_map { |name| Object.const_get(name) if Object.const_defined?(name) }
    end
  end
end
