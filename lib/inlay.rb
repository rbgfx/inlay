# frozen_string_literal: true

require "tessel"
require "termvas"
require "pathname"
require_relative "inlay/version"
require_relative "inlay/config"
require_relative "inlay/adapters"
require_relative "inlay/normalizer"
require_relative "inlay/sizer"
require_relative "inlay/summary"
require_relative "inlay/terminal_output"

module Inlay
  class Error < StandardError; end

  class << self
    def config
      @config ||= Config.new
    end

    def register(klass, &adapter)
      raise ArgumentError, "an adapter block is required" unless adapter

      Adapters.register(klass, adapter)
    end

    def normalize(object, allow_path: false)
      Normalizer.call(object, allow_path: allow_path)
    end

    def displayable?(object)
      normalize(object).displayable?
    rescue StandardError
      false
    end

    def protocol
      TerminalOutput.protocol
    end

    def irb_install!
      require_relative "inlay/irb"
      IRBIntegration.install
    end

    def irb_uninstall!
      IRBIntegration.uninstall if defined?(IRBIntegration)
    end

    def show(object, width: nil, height: nil, scale: :auto, protocol: nil)
      draw(object, normalize(object, allow_path: true), width: width, height: height, scale: scale, protocol: protocol)
    end

    # Shows a result at a prompt. Returns nil for an object that is not displayable.
    def show_result(object, protocol: nil)
      normalized = normalize(object)
      draw(object, normalized, protocol: protocol) if normalized.displayable?
    end

    def play(object, loops: 1, width: nil, height: nil, scale: :auto, protocol: nil)
      loops = Integer(loops)
      raise ArgumentError, "loops must be positive" unless loops.positive?

      normalized = normalize(object, allow_path: true)
      raise ArgumentError, "object has no animation frames" unless normalized.frames

      TerminalOutput.play(normalized.frames, fps: normalized.fps, delays: normalized.delays, loops: loops, width: width, height: height, scale: scale, protocol: protocol)
      Summary.call(object, normalized)
    end

    private

    def draw(object, normalized, **options)
      image = Normalizer.terminal_image(normalized)
      normalized.image ||= image
      TerminalOutput.write(image, **options) if image
      Summary.call(object, normalized)
    end
  end
end
