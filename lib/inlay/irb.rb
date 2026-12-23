# frozen_string_literal: true

require "inlay"
require "irb"
require "irb/inspector"

module Inlay
  module IRBIntegration
    # IRB resets its inspector when a session starts after this file is loaded, as binding.irb does.
    module Setup
      def setup(...)
        super.tap { IRBIntegration.install if IRBIntegration.wrapper }
      end
    end
    private_constant :Setup

    class << self
      attr_reader :original, :wrapper

      def install
        mode = IRB.conf[:INSPECT_MODE]
        selected = mode.is_a?(IRB::Inspector) ? mode : IRB::Inspector::INSPECTORS[mode] || IRB::Inspector::INSPECTORS[mode.to_s] || IRB::Inspector::INSPECTORS[:p]
        return false unless selected

        Tessel::Image.include(ImageInspection)
        IRB.singleton_class.prepend(Setup)
        unless @wrapper && mode.equal?(@wrapper)
          @original = selected
          @original.init
        end
        @protocol = TerminalOutput.protocol
        # IRB before 1.15, which Ruby 3.2 to 3.4 include, passes no output and prints the returned string.
        # A proc would unpack an array that is passed alone.
        @wrapper = IRB::Inspector.new(lambda do |value, output = nil, colorize: true|
          inspect_original = -> { output ? @original.inspect_value(value, output, colorize: colorize) : @original.inspect_value(value) }
          begin
            if Inlay.displayable?(value)
              summary = Inlay.show(value, protocol: @protocol)
              output ? output << summary : summary
            else
              inspect_original.call
            end
          rescue StandardError
            inspect_original.call
          end
        end)
        IRB.conf[:INSPECT_MODE] = @wrapper
        context = IRB.CurrentContext if IRB.respond_to?(:CurrentContext)
        context.inspect_mode = @wrapper if context&.respond_to?(:inspect_mode=)
        true
      end

      def uninstall
        return false unless @wrapper && IRB.conf[:INSPECT_MODE].equal?(@wrapper)

        IRB.conf[:INSPECT_MODE] = @original
        context = IRB.CurrentContext if IRB.respond_to?(:CurrentContext)
        context.inspect_mode = @original if context&.respond_to?(:inspect_mode=)
        @wrapper = @original = @protocol = nil
        true
      end
    end
  end
end

Inlay::IRBIntegration.install
