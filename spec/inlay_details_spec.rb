# frozen_string_literal: true

require "inlay/irb"
require "inlay/pry"
require "inlay/iruby"

RSpec.describe "Details of Inlay" do
  let(:image) { Tessel::Image.from_rgba(2, 1, [255, 0, 0, 255, 0, 0, 255, 255].pack("C*")) }
  let(:output) { Class.new(StringIO) { def tty? = true }.new }

  after { Inlay.instance_variable_set(:@config, nil) }

  it "tells the protocol of the terminal" do
    allow(Inlay::TerminalOutput).to receive(:protocol).and_return(:kitty)

    expect(Inlay.protocol).to eq(:kitty)
  end

  it "compares images by their paths" do
    Dir.mktmpdir do |directory|
      paths = %w[before after].map { |name| File.join(directory, "#{name}.png") }
      File.binwrite(paths[0], Tessel::PNG.encode(image))
      File.binwrite(paths[1], Tessel::PNG.encode(Tessel::Image.new(2, 1, fill: "#ff0000")))

      allow($stdout).to receive(:puts)

      expect(Inlay.diff(*paths, protocol: :none)).to eq("1 differing pixels in 1,0,1,1")
    end
  end

  it "takes the number of loops as text" do
    allow(Inlay::TerminalOutput).to receive(:play).and_return(true)
    Inlay.play({ frames: [image], fps: 5 }, loops: "3")

    expect(Inlay::TerminalOutput).to have_received(:play).with([image], hash_including(loops: 3))
  end

  it "renders a shader of Glaze with 480 by 270 pixels" do
    stub_const("Glaze::Definition", Class.new)
    stub_const("Glaze::Runners::CPU", Struct.new(:definition) { def render(width:, height:) = Tessel::Image.new(width, height) })

    expect(Inlay.show_result(Glaze::Definition.new)).to eq("#<Glaze::Definition 480x270>")
  end

  it "reads a photo on its side at a size that is large enough" do
    skip "needs Tessel 0.6" unless Tessel.respond_to?(:size)

    Dir.mktmpdir do |directory|
      jpeg = Tessel::JPEG.encode(Tessel::Image.new(400, 200, fill: "#3366cc"))
      sizes = (1..8).map do |orientation|
        exif = "Exif\0\0MM\0*".b + [8, 1, 0x112, 3, 1, orientation, 0].pack("NnnnNnn")
        path = File.join(directory, "#{orientation}.jpg")
        File.binwrite(path, jpeg.sub("\xFF\xD8".b) { "\xFF\xD8\xFF\xE1".b + [exif.bytesize + 2].pack("n") + exif })
        Inlay::Normalizer.call(path, allow_path: true, box: [50, 50]).size
      end
      expect(sizes).to eq([[400, 200]] * 4 + [[200, 400]] * 4)

      upright = File.join(directory, "1.jpg")
      read = ->(*box) { Inlay::Normalizer.call(upright, allow_path: true, box: box).image.width }
      expect([read[400, 200], read[300, 150], read[200, 100], read[100, 50], read[50, 25]]).to eq([400, 400, 200, 100, 50])
    end
  end

  describe "the size of an image" do
    # The average of all source pixels below a target pixel, weighted by their area and alpha.
    def average(image, width, height)
      covered = ->(position, source, target) { (0...source).map { |index| [[(position + 1) * source, (index + 1) * target].min - [position * source, index * target].max, 0].max } }
      (0...height).flat_map do |y|
        (0...width).map do |x|
          weights = covered[y, image.height, height].flat_map { |down| covered[x, image.width, width].map { |right| down * right } }
          pixels = weights.zip(image.bytes.bytes.each_slice(4))
          alpha = pixels.sum { |weight, pixel| weight * pixel[3] }
          next [0, 0, 0, 0] if alpha.zero?

          [*(0..2).map { |channel| pixels.sum { |weight, pixel| weight * pixel[3] * pixel[channel] }.fdiv(alpha).round }, alpha.fdiv(weights.sum).round]
        end
      end
    end

    it "is reduced by averages, also with a Termvas that has no area scaler" do
      allow(Termvas::Scaler).to receive(:respond_to?).and_call_original
      allow(Termvas::Scaler).to receive(:respond_to?).with(:area).and_return(false)
      random = Random.new(1)
      # A block of transparent pixels, and others of any alpha.
      bytes = Array.new(40 * 35) { |index| index % 40 < 12 && index / 40 < 12 ? [9, 8, 7, 0] : Array.new(4) { random.rand(256) } }
      picture = Tessel::Image.from_rgba(40, 35, bytes.flatten.pack("C*"))

      [[40, 7], [8, 7], [11, 10], [1, 1], [23, 20]].each do |width, height|
        small = Inlay::Sizer.fit(picture, width: width, height: height, columns: 200, rows: 100, env: {})
        expected = average(picture, small.width, small.height)
        difference = small.bytes.bytes.each_slice(4).zip(expected).map { |pixel, other| pixel.zip(other).map { |a, b| (a - b).abs }.max }.max
        expect(difference).to be <= 1, "#{width}x#{height}: #{difference}"
        expect(small.bytes.encoding).to eq(Encoding::BINARY)
      end
      expect(Inlay::Sizer.fit(picture, width: 8, height: 7, columns: 200, rows: 100, env: {}).bytes.byteslice(0, 8)).to eq("\0".b * 8)
    end

    it "grows by a whole number that leaves both sides in the space" do
      sizes = [[40, 20], [100, 10], [100, 19], [7, 100], [8, 20], [100, 30]].map do |width, height|
        fitted = Inlay::Sizer.fit(Tessel::Image.new(4, 10), width: width, height: height, columns: 200, rows: 100, env: {})
        [fitted.width, fitted.height]
      end
      expect(sizes).to eq([[8, 20], [4, 10], [4, 10], [4, 10], [8, 20], [12, 30]])
    end

    it "is at least one pixel, however small the limit is" do
      space = ->(limit, columns, rows) { (Inlay.config.max_pixels = limit) && Inlay::Sizer.space(columns: columns, rows: rows, env: {}) }

      expect([space[1, 100, 1].min, space[1, 1, 20].min, space[100, 50, 4]]).to eq([1, 1, [25, 4]])
    end
  end

  describe "IRB" do
    let(:integration) { Inlay::IRBIntegration }

    around do |example|
      Inlay.irb_uninstall!
      original = IRB.conf[:INSPECT_MODE]
      example.run
    ensure
      IRB.conf[:INSPECT_MODE] = original
      Inlay.irb_install!
    end

    it "still prints in other sessions after it is removed" do
      Inlay.irb_install!
      wrapper = integration.wrapper
      Inlay.irb_uninstall!

      expect(wrapper.inspect_value(42, +"", colorize: false)).to eq("42")
    end

    it "gets the inspector in the running session too, and its own one back" do
      session = Struct.new(:inspect_mode).new
      allow(IRB).to receive(:CurrentContext).and_return(session)
      Inlay.irb_install!
      original = integration.original
      expect(session.inspect_mode).to equal(integration.wrapper)

      expect(Inlay.irb_uninstall!).to be(true)
      expect([session.inspect_mode, IRB.conf[:INSPECT_MODE]]).to eq([original, original])
      expect([integration.wrapper, integration.original]).to eq([nil, nil])
      expect(Inlay.irb_uninstall!).to be(false)
    end

    it "is left alone without a session, and with one that has no inspector" do
      [nil, Object.new].each do |session|
        allow(IRB).to receive(:CurrentContext).and_return(session)
        expect([Inlay.irb_install!, Inlay.irb_uninstall!]).to eq([true, true])
      end
    end

    it "keeps an inspector that was chosen later" do
      Inlay.irb_install!
      wrapper = integration.wrapper
      other = IRB::Inspector.new(:inspect.to_proc)
      IRB.conf[:INSPECT_MODE] = other

      expect(Inlay.irb_uninstall!).to be(false)
      expect([IRB.conf[:INSPECT_MODE], integration.wrapper]).to eq([other, wrapper])
    end
  end

  describe "Pry" do
    let(:integration) { Inlay::PryIntegration }
    let(:printer) { proc { |output, value, _pry| output << "<#{value}>" } }

    around do |example|
      integration.uninstall
      previous = Pry.config.print
      example.run
    ensure
      integration.uninstall
      Pry.config.print = previous
      integration.install
    end

    it "gets the printer once, and its own one back" do
      Pry.config.print = printer
      expect([integration.install, integration.install]).to eq([true, true])
      expect([integration.original, Pry.config.print]).to eq([printer, integration.wrapper])

      expect(integration.uninstall).to be(true)
      expect([Pry.config.print, integration.wrapper, integration.original]).to eq([printer, nil, nil])
      expect(integration.uninstall).to be(false)
    end

    it "still prints in other sessions after it is removed" do
      Pry.config.print = printer
      integration.install
      wrapper = integration.wrapper
      integration.uninstall
      wrapper.call(output, 42, nil)

      expect(output.string).to eq("<42>")
    end

    it "keeps a printer that was chosen later" do
      integration.install
      wrapper = integration.wrapper
      Pry.config.print = printer

      expect(integration.uninstall).to be(false)
      expect([Pry.config.print, integration.wrapper]).to eq([printer, wrapper])
    end

    it "prints other values and those that cannot be drawn as before" do
      Pry.config.print = printer
      integration.install
      Pry.config.print.call(output, 42, nil)
      allow(Inlay).to receive(:show_result).and_raise("no space")
      Pry.config.print.call(output, :image, nil)

      expect(output.string).to eq("<42><image>")
    end
  end

  describe "IRuby" do
    let(:integration) { Inlay::IRubyIntegration }

    it "leaves the bundle to a class that makes its own" do
      own = Class.new { def to_iruby_mimebundle(include: []) = [{ "text/plain" => include.join }, {}] }
      own.prepend(integration::MimeBundle)

      expect(own.new.to_iruby_mimebundle(include: ["a"])).to eq([{ "text/plain" => "a" }, {}])
    end

    it "shows a drawing as SVG" do
      expect(IRuby::Display.display({ svg: "<svg/>" }, format: "image/svg+xml")).to include("image/svg+xml" => "<svg/>")
    end

    it "makes only the formats that it is asked for" do
      bytes = Tessel::PNG.encode(image)
      chart = { svg: "<svg/>", png: -> { bytes } }
      formats = ->(include) { integration.mimebundle(chart, include: include).first }

      expect(formats[[]]).to eq("image/svg+xml" => "<svg/>", "image/png" => Base64.strict_encode64(bytes))
      expect(formats[["image/png"]].keys).to eq(["image/png"])
      expect(formats[["image/svg+xml", "text/html"]].keys).to eq(["image/svg+xml"])
      expect(formats[["text/html"]]).to eq({})
    end
  end

  describe "in the terminal" do
    let(:terminal) { Inlay::TerminalOutput }

    before { allow(terminal).to receive(:sleep) }

    it "sends every frame of an animation under the same Kitty id" do
      terminal.play([image, image], fps: 5, loops: 2, protocol: :kitty, output: output, env: {})
      terminal.play([image], fps: 5, protocol: :kitty, output: output, env: {})
      ids = output.string.scan(/i=(\d+)/).flatten

      expect([ids.length, ids.first(4).uniq.length, ids.uniq.length]).to eq([5, 1, 2])
    end

    it "leaves the prompt below the last row of an animation" do
      { 1 => 1, 2 => 1, 3 => 2, 4 => 2, 5 => 3 }.each do |height, rows|
        output.truncate(output.rewind)
        terminal.play([Tessel::Image.new(2, height)], fps: 5, scale: :none, protocol: :blocks, output: output, env: {})

        expect(output.string).to start_with("\e[?25l#{"\n" * rows}\e[#{rows}A\e7\e8")
        expect(output.string).to end_with(rows == 1 ? "\e[0m\e8\r\n\e[?25h" : "\e[0m\e8\e[#{rows - 1}B\r\n\e[?25h")
      end
    end

    it "plays with the images of a terminal that has them" do
      terminal.play([image], fps: 5, output: output, env: { "TERM" => "xterm-kitty" })

      expect(output.string).to include("\e_G")
    end

    it "plays quadrants only when they are chosen" do
      skip "needs Termvas 0.9" unless Termvas::Encoders.const_defined?(:Quadrants)

      # Quadrants keep all eight columns in a width of four characters, and fill the lower half of the only row.
      row = (0...8).flat_map { |x| [x * 30, 0, 255 - (x * 30), 255] }.pack("C*")
      wide = Tessel::Image.from_rgba(8, 3, row * 3)
      drawn = lambda do |env = {}, **options|
        output.truncate(output.rewind)
        terminal.play([wide], fps: 5, width: 4, output: output, env: env, **options)
        output.string[/\e8(.*?)\e8/m, 1]
      end
      half = Inlay::Sizer.fit(wide, width: 4, env: {})
      blocks = Termvas::Encoders::Blocks.encode(half.bytes, 4, 1).delete_prefix("\e[H").delete_suffix("\r\n")
      full = Tessel::Image.new(8, 2, fill: Inlay.config.background).blit(Tessel::Image.from_rgba(8, 1, row), 0, 0)
      quadrants = Termvas::Encoders::Quadrants.encode(full.bytes, 8, 2).delete_prefix("\e[H").delete_suffix("\r\n")

      expect([drawn.call, drawn.call(protocol: :quadrants), drawn.call({ "TERMVAS_PROTOCOL" => "quadrants" })]).to eq([blocks, quadrants, quadrants])
    end

    it "keeps Kitty ids inside 31 bits" do
      terminal.instance_variable_set(:@kitty_id, 2_147_483_646)
      3.times { terminal.write(image, protocol: :kitty, output: output, env: {}) }

      expect(output.string.scan(/i=(\d+)/).flatten.map(&:to_i)).to eq([2_147_483_647, 1, 2])
    end
  end
end
