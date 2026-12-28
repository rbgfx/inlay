# frozen_string_literal: true

module Inlay
  module TerminalOutput
    PROTOCOLS = %i[kitty iterm2 sixel quadrants blocks none].freeze
    CHARACTERS = %i[quadrants blocks].freeze
    private_constant :PROTOCOLS, :CHARACTERS

    module_function

    def protocol(output: $stdout, env: ENV)
      return :none unless enabled?(output: output, env: env)

      # Kitty's variable survives inside tmux and GNU screen, which do not pass image sequences on by default.
      selected = (env.key?("TMUX") || env.key?("STY")) && !env.key?("TERMVAS_PROTOCOL") ? :blocks : Termvas::Detector.protocol(env)
      return :none if CHARACTERS.include?(selected) && env.key?("NO_COLOR")

      # Quadrants show twice the detail of half blocks. Termvas has them since 0.9.
      selected == :blocks && !env.key?("TERMVAS_PROTOCOL") && Termvas::Encoders.const_defined?(:Quadrants) ? :quadrants : selected
    end

    # The width and the height in pixels that an image can take. Without a terminal, one pixel is enough.
    def space(width: nil, height: nil, protocol: nil, output: $stdout, env: ENV)
      selected = resolve(protocol, output: output, env: env)
      return [1, 1] if selected == :none

      space = Sizer.space(width: width, height: height, protocol: selected, env: env)
      selected == :quadrants ? space.map { |side| side * 2 } : space
    end

    def write(image, width: nil, height: nil, scale: :auto, protocol: nil, output: $stdout, env: ENV)
      selected = resolve(protocol, output: output, env: env)
      return false unless drawable?(image, selected, output: output, env: env)

      image = Sizer.fit(image, width: width, height: height, scale: scale, protocol: selected, env: env)
      output.write(encode(image, selected, kitty_id: next_kitty_id))
      output.write("\n")
      true
    end

    def play(frames, fps: nil, delays: nil, loops: 1, width: nil, height: nil, scale: :auto, protocol: nil, output: $stdout, env: ENV)
      selected = resolve(protocol, output: output, env: env)
      # Quadrants take longer, which suits an image that stands still.
      selected = :blocks if selected == :quadrants && !protocol && !env.key?("TERMVAS_PROTOCOL")
      return false unless frames.all? { |frame| drawable?(frame, selected, output: output, env: env) }

      kitty_id = next_kitty_id
      encoded = Hash.new do |cache, index|
        frame = Sizer.fit(frames[index], width: width, height: height, scale: scale, protocol: selected, env: env)
        cache[index] = [encode(frame, selected, kitty_id: kitty_id), rows(frame, selected, env: env)]
      end
      rows = encoded[0].last
      output.write("\e[?25l#{"\n" * rows}\e[#{rows}A\e7")
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      begin
        loops.times do
          frames.each_index do |index|
            output.write("\e8#{encoded[index].first}")
            output.flush
            now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            deadline = [deadline + (delays ? delays[index] : 1.0 / fps), now].max
            sleep(deadline - now)
          end
        end
      ensure
        output.write("\e8#{"\e[#{rows - 1}B" if rows > 1}\r\n\e[?25h")
        output.flush
      end
      true
    end

    def resolve(protocol, output:, env:)
      selected = (protocol || self.protocol(output: output, env: env)).to_sym
      raise ArgumentError, "unknown protocol: #{selected}; use :kitty, :iterm2, :sixel, :quadrants, :blocks, or :none" unless PROTOCOLS.include?(selected)

      selected
    end
    private_class_method :resolve

    def drawable?(image, protocol, output:, env:)
      return false unless enabled?(output: output, env: env) && protocol != :none
      return false if CHARACTERS.include?(protocol) && env.key?("NO_COLOR")

      (1..Inlay.config.max_source_pixels).cover?(image.width * image.height)
    end
    private_class_method :drawable?

    def rows(image, protocol, env:)
      cell_height = CHARACTERS.include?(protocol) ? 2 : Termvas::Terminal.new(input: $stdout, alt_screen: false, env: env).cell_size.last
      (image.height.to_f / cell_height).ceil
    end
    private_class_method :rows

    # Termvas positions some frames at the top left of the screen, but a prompt needs them at the cursor.
    def encode(image, protocol, kitty_id:)
      case protocol
      when :blocks
        Termvas::Encoders::Blocks.encode(flatten(image).bytes, image.width, image.height).delete_prefix("\e[H").delete_suffix("\r\n")
      when :quadrants
        Termvas::Encoders::Quadrants.encode(flatten(image, image.height.ceildiv(2) * 2).bytes, image.width, image.height.ceildiv(2) * 2).delete_prefix("\e[H").delete_suffix("\r\n")
      when :kitty then Termvas::Encoders::Kitty.encode(image.bytes, image.width, image.height, id: kitty_id)
      when :iterm2
        Termvas::Encoders::ITerm2.encode(Tessel::PNG.encode(image), width: image.width, height: image.height).delete_prefix("\e[H")
      when :sixel then Termvas::Encoders::Sixel.encode(flatten(image).bytes, image.width, image.height)
      end
    end
    private_class_method :encode

    def flatten(image, height = image.height)
      Tessel::Image.new(image.width, height, fill: Inlay.config.background).blit(image, 0, 0)
    end
    private_class_method :flatten

    def enabled?(output:, env:)
      Inlay.config.enabled && output.tty? && env["INLAY"] != "off" && env["TERM"] != "dumb" && !ci?(env)
    end
    private_class_method :enabled?

    # Some CI services run commands in a terminal of their own and store its output as a log.
    def ci?(env)
      !["", "false"].include?(env["CI"].to_s) && !env.key?("TERMVAS_PROTOCOL")
    end
    private_class_method :ci?

    def next_kitty_id
      @kitty_id_lock ||= Mutex.new
      @kitty_id_lock.synchronize { @kitty_id = ((@kitty_id || Random.rand(2_147_483_647)) % 2_147_483_647) + 1 }
    end
    private_class_method :next_kitty_id
  end
end
