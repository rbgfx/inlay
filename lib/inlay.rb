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

    # Prints the summary where no image can be drawn, so that a log still says what the object is.
    def show(object, width: nil, height: nil, scale: :auto, protocol: nil)
      normalized = Normalizer.call(object, allow_path: true, box: TerminalOutput.space(width: width, height: height, protocol: protocol))
      scale = :pixel if scale == :auto && normalized.icons
      draw(object, normalized, width: width, height: height, scale: scale, protocol: protocol) do |summary|
        $stdout.puts summary
      end
    end

    # Shows two images and what differs between them, side by side. Returns a sentence about the difference.
    def diff(before, after, **options)
      begin
        require "lookalike"
      rescue LoadError
        raise Error, "Inlay.diff needs Lookalike; run `gem install lookalike`"
      end
      images = [before, after].map do |object|
        Normalizer.terminal_image(Normalizer.call(object, allow_path: true, still: true)) or raise ArgumentError, "not an image: #{Summary.call(object, Normalized.new)}"
      end
      result = Lookalike.compare(*images)
      show(result.diff_pixels.zero? ? images : [*images, result.diff_image], **options)
      return "no differing pixels" if result.diff_pixels.zero?

      "#{result.diff_pixels} differing pixels in #{result.bounding_box.join(",")}"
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

      played = TerminalOutput.play(normalized.frames, fps: normalized.fps, delays: normalized.delays, loops: loops, width: width, height: height, scale: scale, protocol: protocol)
      summary = Summary.call(object, normalized)
      $stdout.puts summary unless played
      summary
    end

    private

    def draw(object, normalized, **options)
      image = Normalizer.terminal_image(normalized)
      normalized.image ||= image
      drawn = TerminalOutput.write(image, **options) if image
      summary = Summary.call(object, normalized)
      yield summary if block_given? && !drawn
      summary
    end
  end
end
