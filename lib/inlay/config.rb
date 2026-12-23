# frozen_string_literal: true

module Inlay
  class Config
    DEFAULT_MAX_PIXELS = 1_048_576
    DEFAULT_MAX_SOURCE_PIXELS = 33_554_432
    private_constant :DEFAULT_MAX_PIXELS, :DEFAULT_MAX_SOURCE_PIXELS

    attr_accessor :enabled
    attr_reader :max_rows, :max_pixels, :background

    def initialize
      @enabled = true
      @max_rows = 24
      @max_pixels = DEFAULT_MAX_PIXELS
      self.background = [0, 0, 0]
    end

    def max_rows=(value)
      @max_rows = positive_integer(value, :max_rows)
    end

    def max_pixels=(value)
      @max_pixels = positive_integer(value, :max_pixels)
    end

    # A max_pixels below the default also limits the source, as it did before the two limits were separate.
    def max_source_pixels
      return @max_source_pixels if @max_source_pixels

      @max_pixels < DEFAULT_MAX_PIXELS ? @max_pixels : [DEFAULT_MAX_SOURCE_PIXELS, @max_pixels].max
    end

    def max_source_pixels=(value)
      @max_source_pixels = positive_integer(value, :max_source_pixels)
    end

    def background=(value)
      @background = [*Tessel::Color.pack(value).bytes.first(3), 255].freeze
    end

    private

    def positive_integer(value, name)
      number = Integer(value)
      raise ArgumentError, "#{name} must be positive" unless number.positive?

      number
    rescue ArgumentError, TypeError
      raise ArgumentError, "#{name} must be a positive integer"
    end
  end
end
