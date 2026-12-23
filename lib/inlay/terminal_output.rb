# frozen_string_literal: true

module Inlay
  module TerminalOutput
    module_function

    def protocol(output: $stdout, env: ENV)
      return :none unless enabled?(output: output, env: env)

      selected = Termvas::Detector.protocol(env)
      return :none if selected == :blocks && env.key?("NO_COLOR")

      selected
    end

    def write(image, width: nil, height: nil, scale: :auto, protocol: nil, output: $stdout, env: ENV)
      selected = (protocol || self.protocol(output: output, env: env)).to_sym
      return false unless enabled?(output: output, env: env) && selected != :none
      return false if selected == :blocks && env.key?("NO_COLOR")
      return false if image.width * image.height > Inlay.config.max_pixels
      return false if image.width.zero? || image.height.zero?

      image = Sizer.fit(image, width: width, height: height, scale: scale, protocol: selected, env: env)
      encoded = encode(image, selected, kitty_id: next_kitty_id)
      return false unless encoded

      output.write(encoded)
      output.write("\n")
      true
    end

    # Termvas positions some frames at the top left of the screen, but a prompt needs them at the cursor.
    def encode(image, protocol, kitty_id:)
      case protocol
      when :blocks
        Termvas::Encoders::Blocks.encode(flatten(image).bytes, image.width, image.height).delete_prefix("\e[H").delete_suffix("\r\n")
      when :kitty then Termvas::Encoders::Kitty.encode(image.bytes, image.width, image.height, id: kitty_id)
      when :iterm2
        Termvas::Encoders::ITerm2.encode(Tessel::PNG.encode(image), width: image.width, height: image.height).delete_prefix("\e[H")
      when :sixel then Termvas::Encoders::Sixel.encode(flatten(image).bytes, image.width, image.height)
      end
    end
    private_class_method :encode

    def flatten(image)
      Tessel::Image.new(image.width, image.height, fill: Inlay.config.background).blit(image, 0, 0)
    end
    private_class_method :flatten

    def enabled?(output:, env:)
      Inlay.config.enabled && output.tty? && env["INLAY"] != "off" && env["TERM"] != "dumb"
    end
    private_class_method :enabled?

    def next_kitty_id
      @kitty_id_lock ||= Mutex.new
      @kitty_id_lock.synchronize { @kitty_id = ((@kitty_id || Random.rand(2_147_483_647)) % 2_147_483_647) + 1 }
    end
    private_class_method :next_kitty_id
  end
end
