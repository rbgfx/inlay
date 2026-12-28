# frozen_string_literal: true

require "bundler"
require "open3"
require "pty"

RSpec.describe Inlay do
  let(:image) { Tessel::Image.from_rgba(2, 1, [255, 0, 0, 255, 0, 0, 255, 255].pack("C*") ) }

  it "normalizes images and supported to_inlay values" do
    value = Object.new
    expected_image = image
    value.define_singleton_method(:to_inlay) { { svg: "<svg/>", png: -> { expected_image } } }

    expect(described_class.displayable?(image)).to be(true)
    expect(described_class.normalize(value).svg).to eq("<svg/>")
    expect(described_class.normalize(value).png.call).to equal(image)
  end

  it "normalizes PNG byte strings" do
    png = Tessel::PNG.encode(image)

    expect(described_class.normalize({ png: png }).png).to equal(png)
    expect(Inlay::Normalizer.terminal_image(described_class.normalize({ png: png })).bytes).to eq(image.bytes)
  end

  it "rejects recursive or malformed animation protocols" do
    recursive = Object.new
    recursive.define_singleton_method(:to_inlay) { recursive }

    expect { described_class.normalize(recursive) }.to raise_error(Inlay::Error, /recursive/)
    expect { described_class.normalize({ frames: [Object.new], fps: 10 }) }.to raise_error(TypeError, /Tessel::Image/)
    expect { described_class.normalize({ frames: [image], fps: 0 }) }.to raise_error(TypeError, /positive/)
    expect { described_class.normalize({ frames: [image], fps: Float::INFINITY }) }.to raise_error(TypeError, /positive/)
    expect { described_class.normalize({ frames: [image], fps: Complex(1, 1) }) }.to raise_error(TypeError, /positive/)
    expect { described_class.normalize({ frames: [], fps: 10 }) }.to raise_error(ArgumentError, "frames must not be empty")
    expect { described_class.normalize({ png: 5 }) }.to raise_error(TypeError, "png must be bytes or a callable")
    expect { described_class.normalize({ svg: 5 }) }.to raise_error(TypeError, "svg must be a String")
    expect(described_class.displayable?(recursive)).to be(false)
    expect { described_class.normalize({ frames: [image], delays: [0] }) }.to raise_error(TypeError, /delays/)
    expect { described_class.normalize({ frames: [image, image], delays: [0.1] }) }.to raise_error(TypeError, /delays/)
  end

  it "does not interpret ordinary strings as paths, even when they exist" do
    file = Tempfile.new(["inlay", ".txt"])
    file.write("not an image")
    file.close

    expect(described_class.displayable?(file.path)).to be(false)
    expect(described_class.show(file.path)).to eq("#<String>")
    expect { described_class.normalize(Pathname(file.path), allow_path: true) }.to raise_error(Tessel::UnsupportedError)
  ensure
    file&.unlink
  end

  it "shows what a to_inlay method or an adapter returns, also a path or PNG bytes" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "image.png")
      image.write(path)
      object = Struct.new(:to_inlay)

      expect(described_class.normalize(object.new(path), allow_path: true).image.bytes).to eq(image.bytes)
      expect(described_class.displayable?(object.new(path))).to be(false)
      expect(described_class.show(object.new({ png: -> { File.binread(path) } }))).to end_with(" 2x1>")
      expect(described_class.show(object.new({ png: -> { object.new(image) } }))).to end_with(" 2x1>")
      expect(described_class.normalize(object.new(42)).displayable?).to be(false)
    end
    expect { described_class.register(Class.new) }.to raise_error(ArgumentError, "an adapter block is required")
    expect { described_class.register("Image") { image } }.to raise_error(TypeError, "adapter key must be a Class or Module")
  end

  it "names the class of an object without a named class" do
    klass = Class.new

    expect(described_class.show(klass.new)).to eq("##{klass.inspect.sub("#<", "<#<")}>")
  end

  it "starts with the limits of the README" do
    config = Inlay::Config.new

    expect([config.enabled, config.max_rows, config.max_pixels, config.max_source_pixels]).to eq([true, 24, 1_048_576, 33_554_432])
    expect(config.background).to eq([0, 0, 0, 255])
  end

  it "shows two images with their difference" do
    other = image.dup
    other[1, 0] = [0, 0, 0, 255]
    shown = []
    allow(Inlay::TerminalOutput).to receive(:write) { |row, **| shown << row }

    expect(described_class.diff(image, { png: Tessel::PNG.encode(other) }, width: 20)).to eq("1 differing pixels in 1,0,1,1")
    expect(described_class.diff(image, image)).to eq("no differing pixels")
    expect(shown.map(&:width)).to eq([2 * 3 + 2 * 2, 2 * 2 + 2])
    expect(shown[0].crop(4, 0, 2, 1).bytes).to eq(other.bytes)
    expect { described_class.diff(image, 5) }.to raise_error(ArgumentError, "not an image: #<Integer>")
  end

  describe "an array of images" do
    let(:other) { Tessel::Image.new(4, 3, fill: "#00ff00") }

    def shown(value, **options)
      drawn = nil
      allow(Inlay::TerminalOutput).to receive(:write) { |row, **given| drawn = [row, given[:scale]] }
      described_class.show(value, **options)
      drawn
    end

    it "places displayable values and paths side by side" do
      Dir.mktmpdir do |directory|
        path = File.join(directory, "other.png")
        other.write(path)
        row, = shown([image, path, { frames: [image, other], fps: 5 }])

        expect([row.width, row.height]).to eq([2 + 2 + 4 + 2 + 2, 3])
        expect(row.crop(0, 0, 2, 1).bytes).to eq(image.bytes)
        expect(row.crop(4, 0, 4, 3).bytes).to eq(other.bytes)
        expect(row.crop(10, 0, 2, 1).bytes).to eq(image.bytes)
        expect(row.crop(0, 1, 4, 2).bytes.bytes.uniq).to eq([0])
      end
    end

    it "places more than four images in rows" do
      images = Array.new(10) { |index| Tessel::Image.new(index == 4 ? 30 : 20, index == 9 ? 25 : 20, fill: [index, 0, 0, 255]) }
      sheet, = shown(images)
      places = images.each_index.map { |index| (0...sheet.height).to_a.product((0...sheet.width).to_a).find { |y, x| sheet[x, y] == [index, 0, 0, 255] } }

      expect(places).to eq([0, 22, 44].product([0, 22, 44, 66]).first(10).map { |y, x| [y, x + (x > 0 ? 10 : 0)] })
      expect([sheet.width, sheet.height]).to eq([96, 69])
      expect(shown(images.first(4)).first.height).to eq(20)
    end

    it "chooses the rows that show the images largest" do
      sizes = ->(count, width, height) { shown(Array.new(count) { Tessel::Image.new(width, height, fill: "#ffffff") }).first.then { |sheet| [sheet.width, sheet.height] } }

      expect(sizes.call(5, 20, 20)).to eq([3 * 20 + 2 * 2, 2 * 20 + 2])
      expect(sizes.call(5, 100, 2)).to eq([100, 5 * 2 + 4 * 2])
      expect(sizes.call(5, 2, 100)).to eq([5 * 2 + 4 * 2, 100])
    end

    it "leaves 2% of the width between the images" do
      widths = [[74, 75], [75, 75]].map { |pair| shown(pair.map { |width| Tessel::Image.new(width, 40) }).first.width }

      expect(widths).to eq([149 + 2, 150 + 3])
    end

    it "prints the class of an array with an image that only a browser can draw" do
      expect(described_class.show([image, { svg: "<svg/>" }])).to eq("#<Array>")
    end

    it "enlarges a row of small images like a single one" do
      large = Tessel::Image.new(33, 4)

      expect(shown([Tessel::Image.new(32, 32)] * 3).last).to eq(:pixel)
      expect(shown([image, large]).last).to eq(:auto)
      expect(shown([image, image], scale: :none).last).to eq(:none)
    end

    it "reads large JPEG photos at a common part of their size, and still names the full size" do
      skip "needs a newer Tessel" unless Tessel.respond_to?(:size)

      Dir.mktmpdir do |directory|
        paths = { "large.jpg" => [400, 200, "#3366cc"], "small.jpg" => [200, 100, "#cc6633"] }.map do |name, (width, height, color)|
          File.join(directory, name).tap { |path| Tessel::Image.new(width, height, fill: color).write(path) }
        end
        row, = shown(paths, protocol: :blocks, width: 60)

        expect([row.width, row.height]).to eq([100 + 3 + 50, 50])
        expect(described_class.show(paths, protocol: :blocks, width: 60)).to eq("#<Array 612x200>")
        expect(shown([paths.first, image], protocol: :blocks, width: 60).first.height).to eq(200)
        expect(described_class.normalize(paths, allow_path: true).image.height).to eq(200)
      end
    end

    it "prints the class of an array with other values" do
      [[], [image, 1], [image, nil], [[image]]].each do |value|
        expect { expect(described_class.show(value)).to eq("#<Array>") }.to output("#<Array>\n").to_stdout
      end
      expect(described_class.displayable?([image])).to be(false)
    end
  end

  it "enlarges only small images, unless the mode says otherwise" do
    sizes = lambda do |width, height, scale = :auto|
      fitted = Inlay::Sizer.fit(Tessel::Image.new(width, height), width: 100, height: 100, scale: scale, protocol: :kitty, env: { "COLUMNS" => "80", "LINES" => "24" })
      [fitted.width, fitted.height]
    end

    expect(sizes.call(32, 32)).to eq([96, 96])
    expect([sizes.call(33, 8), sizes.call(8, 33)]).to eq([[33, 8], [8, 33]])
    expect([sizes.call(33, 8, :pixel), sizes.call(8, 8, :fit), sizes.call(8, 8, :none)]).to eq([[99, 24], [8, 8], [8, 8]])
    expect([sizes.call(0, 8), sizes.call(8, 0)]).to eq([[0, 8], [8, 0]])
    expect { sizes.call(8, 8, :large) }.to raise_error(ArgumentError, "unknown scale mode: large; use auto, fit, pixel, or none")
    expect { Inlay::Sizer.fit("image") }.to raise_error(TypeError, "expected a Tessel::Image")
  end

  it "leaves two lines of the terminal free and keeps the shape of the space under the pixel limit" do
    space = ->(env, protocol = :blocks, **options) { Inlay::Sizer.space(protocol: protocol, env: env, **options) }
    cells = { "COLUMNS" => "80", "LINES" => "24", "TERMVAS_CELL_WIDTH" => "4096", "TERMVAS_CELL_HEIGHT" => "4096" }

    expect(space.call({ "COLUMNS" => "80", "LINES" => "24" })).to eq([80, 22 * 2])
    expect(space.call({ "COLUMNS" => "80", "LINES" => "2" })).to eq([80, 2])
    # 80 by 22 square cells have 1,048,576 pixels when a side of a cell is 24.408 pixels.
    expect(space.call(cells, :kitty)).to eq([1952, 536])
    expect { described_class.show(image, width: 0, protocol: :blocks) }.to raise_error(ArgumentError, "display dimensions must be positive")
    expect { described_class.show(image, height: 0, protocol: :blocks) }.to raise_error(ArgumentError, "display dimensions must be positive")
  end

  it "limits and scales pixels while preserving alpha-aware averages" do
    fitted = Inlay::Sizer.fit(image, width: 1, height: 1)

    expect([fitted.width, fitted.height]).to eq([1, 1])
    expect(fitted.bytes.bytes).to eq([128, 0, 128, 255])
    expect(Inlay::Sizer.fit(image, width: 8, height: 8, scale: :pixel).width).to eq(8)
    expect(Inlay::Sizer.fit(image, width: 8, height: 8).width).to eq(8)
    tall_image = Tessel::Image.from_rgba(1, 100, ([0, 0, 0, 255] * 100).pack("C*"))
    expect(Inlay::Sizer.fit(tall_image, width: 100, height: 100).height).to be <= Inlay.config.max_rows * 2
  end

  it "fits protocol images to terminal cell dimensions" do
    large_image = Tessel::Image.from_rgba(100, 100, ([0, 0, 0, 255] * 10_000).pack("C*"))
    env = { "COLUMNS" => "80", "LINES" => "24", "TERMVAS_CELL_WIDTH" => "10", "TERMVAS_CELL_HEIGHT" => "20" }

    blocks = Inlay::Sizer.fit(large_image, scale: :fit, protocol: :blocks, env: env)
    kitty = Inlay::Sizer.fit(large_image, scale: :fit, protocol: :kitty, env: env)
    expect([blocks.width, blocks.height]).to eq([44, 44])
    expect([kitty.width, kitty.height]).to eq([100, 100])

    oversized_cells = { "COLUMNS" => "80", "LINES" => "24", "TERMVAS_CELL_WIDTH" => "4096", "TERMVAS_CELL_HEIGHT" => "4096" }
    bounded = Inlay::Sizer.fit(image, scale: :pixel, protocol: :kitty, env: oversized_cells)
    expect(bounded.width * bounded.height).to be <= Inlay.config.max_pixels
  end

  it "fits images to the output terminal when the input is redirected" do
    root = File.expand_path("..", __dir__)
    script = 'require "inlay"; Inlay::TerminalOutput.write(Tessel::Image.new(400, 100), protocol: :blocks, env: {})'
    PTY.open do |master, slave|
      slave.winsize = [10, 30]
      pid = Process.spawn(Gem.ruby, "-I#{root}/lib", "-e", script, in: File::NULL, out: slave)
      slave.close
      drawn = "".b
      begin
        loop { drawn << master.readpartial(4096) }
      rescue EOFError, Errno::EIO
        Process.wait(pid)
      end

      expect(drawn.lines.first.gsub(/\e\[[\d;]*[A-Za-z]/n, "").force_encoding(Encoding::UTF_8).delete("\r\n").length).to eq(30)
    end
  end

  it "names an unknown protocol even where no image can be drawn" do
    message = "unknown protocol: kity; use :kitty, :iterm2, :sixel, :quadrants, :blocks, or :none"
    expect { Inlay.show(image, protocol: :kity) }.to raise_error(ArgumentError, message)
    expect { Inlay.play({ frames: [image], fps: 10 }, protocol: :kity) }.to raise_error(ArgumentError, message)
  end

  it "writes through the selected Termvas encoder only to a TTY" do
    output = Class.new(StringIO) { def tty? = true }.new

    expect(Inlay::TerminalOutput.write(image, width: 2, height: 1, protocol: :blocks, output: output, env: {})).to be(true)
    expect(output.string).to include("▀")
    expect(output.string).to end_with("\n")
    expect(Inlay::TerminalOutput.write(image, width: 2, height: 1, protocol: :blocks, output: StringIO.new, env: {})).to be(false)
    expect(Inlay::TerminalOutput.protocol(output: output, env: { "TERM" => "dumb" })).to eq(:none)
    expect(Inlay::TerminalOutput.write(image, width: 2, height: 1, protocol: :blocks, output: output, env: { "NO_COLOR" => "1" })).to be(false)
    expect(Inlay::TerminalOutput.write(image, width: 2, height: 1, protocol: :blocks, output: output, env: { "INLAY" => "off" })).to be(false)
  end

  it "falls back to characters inside tmux and GNU screen" do
    characters = Termvas::Encoders.const_defined?(:Quadrants) ? :quadrants : :blocks
    output = Class.new(StringIO) { def tty? = true }.new
    env = { "KITTY_WINDOW_ID" => "1", "TMUX" => "/tmp/tmux,1,0" }

    expect(Inlay::TerminalOutput.protocol(output: output, env: env)).to eq(characters)
    expect(Inlay::TerminalOutput.protocol(output: output, env: { "KITTY_WINDOW_ID" => "1", "STY" => "1.ttys001" })).to eq(characters)
    expect(Inlay::TerminalOutput.protocol(output: output, env: env.merge("TERMVAS_PROTOCOL" => "blocks"))).to eq(:blocks)
    expect(Inlay::TerminalOutput.protocol(output: output, env: env.merge("TERMVAS_PROTOCOL" => "sixel"))).to eq(:sixel)
    expect(Inlay::TerminalOutput.protocol(output: output, env: env.merge("NO_COLOR" => "1"))).to eq(:none)
    expect(Inlay::TerminalOutput.protocol(output: output, env: env.merge("TERMVAS_PROTOCOL" => "sixel", "NO_COLOR" => "1"))).to eq(:sixel)
  end

  it "shows twice the detail from left to right in a still image, but not in an animation" do
    skip "needs Termvas 0.9" unless Termvas::Encoders.const_defined?(:Quadrants)
    terminal = Class.new(StringIO) { def tty? = true }
    # Four stripes, one of them narrower than a character.
    stripes = Tessel::Image.new(8, 5, fill: "#ffffff").fill_rect(1, 0, 1, 5, "#ff0000")
    env = { "COLORTERM" => "truecolor" }
    still, moving, enlarged = Array.new(3) { terminal.new }
    Inlay::TerminalOutput.write(stripes, width: 4, scale: :fit, output: still, env: env)
    Inlay::TerminalOutput.play([stripes], fps: 1000, width: 4, scale: :fit, output: moving, env: env)
    Inlay::TerminalOutput.write(stripes, width: 16, output: enlarged, env: env)

    expect(still.string).to include("▌").or include("▐")
    expect(moving.string).not_to match(/[▌▐]/)
    lines = enlarged.string.gsub(/\e\[[\d;]*m/, "").split("\r\n")
    expect([lines.length, lines.map { |line| line.chomp.length }.uniq]).to eq([5, [16]])
  end

  it "gives quadrants two pixels for each square one, however an image is scaled" do
    skip "needs Termvas 0.9" unless Termvas::Encoders.const_defined?(:Quadrants)
    sizes = lambda do |width, height, scale|
      %i[blocks quadrants].map { |protocol| Inlay::Sizer.fit(Tessel::Image.new(width, height), width: 40, height: 40, scale: scale, protocol: protocol, env: {}).then { |fitted| [fitted.width, fitted.height] } }
    end
    expect(sizes.call(10, 10, :pixel)).to eq([[40, 40], [80, 40]])
    expect(sizes.call(40, 40, :none)).to eq([[40, 40], [80, 40]])
    expect(sizes.call(60, 30, :fit)).to eq([[40, 20], [80, 20]])
    expect(sizes.call(400, 100, :fit)).to eq([[40, 10], [80, 10]])
    output = Class.new(StringIO) { def tty? = true }.new
    blocks, quadrants = %i[blocks quadrants].map { |protocol| Inlay::TerminalOutput.space(protocol: protocol, output: output, env: {}) }
    expect(quadrants).to eq(blocks.map { |side| side * 2 })
  end

  it "supports each Termvas image encoder" do
    %i[blocks kitty iterm2 sixel].each do |protocol|
      output = Class.new(StringIO) { def tty? = true }.new
      expect(Inlay::TerminalOutput.write(image, width: 2, height: 1, protocol: protocol, output: output, env: {})).to be(true)
    end
  end

  it "draws at the cursor instead of the top left of the screen" do
    %i[blocks kitty iterm2 sixel].each do |protocol|
      output = Class.new(StringIO) { def tty? = true }.new
      Inlay::TerminalOutput.write(image, width: 2, height: 2, protocol: protocol, output: output, env: {})
      expect(output.string).not_to include("\e[H")
      expect(output.string.scan("\n").length).to eq(1)
    end
  end

  it "composites transparent pixels over the configured background" do
    background = Inlay.config.background
    pixels = Tessel::Image.from_rgba(1, 2, [255, 255, 255, 0, 200, 0, 0, 128].pack("C*"))
    output = Class.new(StringIO) { def tty? = true }.new
    options = { width: 1, height: 2, protocol: :blocks, output: output, env: {} }

    Inlay::TerminalOutput.write(pixels, **options)
    expect(output.string).to start_with("\e[38;2;0;0;0m\e[48;2;100;0;0m")
    output.truncate(output.rewind)
    Inlay.config.background = "#ffffff"
    Inlay::TerminalOutput.write(pixels, **options)
    expect(output.string).to start_with("\e[38;2;255;255;255m\e[48;2;227;127;127m")
    expect { Inlay.config.background = "whitish" }.to raise_error(ArgumentError)
  ensure
    Inlay.config.background = background
  end

  it "shows an image from a path string" do
    Tempfile.create(["inlay", ".png"]) do |file|
      File.binwrite(file.path, Tessel::PNG.encode(image))

      expect(described_class.normalize(file.path, allow_path: true).image.bytes).to eq(image.bytes)
    end
  end

  it "does not send empty images to terminal encoders" do
    output = Class.new(StringIO) { def tty? = true }.new
    empty = Tessel::Image.from_rgba(0, 1, "")

    expect(Inlay::TerminalOutput.write(empty, protocol: :iterm2, output: output, env: {})).to be(false)
    expect(output.string).to be_empty
  end

  it "honors the enabled flag and maximum pixel limit" do
    output = Class.new(StringIO) { def tty? = true }.new
    enabled = Inlay.config.enabled
    max_pixels = Inlay.config.max_pixels

    Inlay.config.enabled = false
    expect(Inlay::TerminalOutput.write(image, protocol: :blocks, output: output, env: {})).to be(false)
    Inlay.config.enabled = true
    Inlay.config.max_pixels = 1
    expect(Inlay::TerminalOutput.write(image, protocol: :blocks, output: output, env: {})).to be(false)
  ensure
    Inlay.config.enabled = enabled
    Inlay.config.max_pixels = max_pixels
  end

  context "with an image over the display limit" do
    let(:red_and_blue) { [200, 0, 0, 255, 0, 0, 100, 255].pack("C*") * 600 * 500 }
    let(:large) { Tessel::Image.from_rgba(1200, 1000, red_and_blue + [0, 255, 0, 255].pack("C*") * 1200 * 500) }

    after { Inlay.instance_variable_set(:@config, nil) }

    it "shows a reduced image" do
      output = Class.new(StringIO) { def tty? = true }.new
      fitted = Inlay::Sizer.fit(large, width: 12, height: 10)

      expect([fitted.width, fitted.height]).to eq([12, 10])
      expect(fitted.bytes.bytes.each_slice(4).to_a).to eq([[100, 0, 50, 255]] * 60 + [[0, 255, 0, 255]] * 60)
      expect(Inlay::TerminalOutput.write(large, protocol: :blocks, output: output, env: {})).to be(true)
      expect(output.string).to include("\e[48;2;100;0;50m", "\e[48;2;0;255;0m")
    end

    it "averages transparent pixels by their alpha" do
      transparent = Tessel::Image.from_rgba(1200, 1000, [255, 0, 0, 255, 0, 0, 255, 0].pack("C*") * 600 * 1000)

      expect(Inlay::Sizer.fit(transparent, width: 12, height: 10).bytes.bytes.each_slice(4).uniq).to eq([[255, 0, 0, 128]])
    end

    it "reads it from a path unless it exceeds the source limit" do
      Tempfile.create(["inlay", ".ppm"]) do |file|
        large.write(file.path)

        expect { Inlay.show(file.path) }.to output("#<String #{File.basename(file.path).inspect} 1200x1000>\n").to_stdout
        Inlay.config.max_source_pixels = 1_199_999
        expect { Inlay.show(file.path) }.to raise_error(Tessel::LimitError)
      end
      expect(Inlay::TerminalOutput.write(large, protocol: :blocks, output: Class.new(StringIO) { def tty? = true }.new, env: {})).to be(false)
    end

    it "keeps a lowered pixel limit in force for the source" do
      Inlay.config.max_pixels = 1_000

      expect(Inlay.config.max_source_pixels).to eq(1_000)
      Inlay.config.max_pixels = 50_000_000
      expect(Inlay.config.max_source_pixels).to eq(50_000_000)
      expect { Inlay.config.max_source_pixels = 0 }.to raise_error(ArgumentError)
    end
  end

  it "assigns each Kitty transmission a new image identifier" do
    output = Class.new(StringIO) { def tty? = true }.new
    2.times { Inlay::TerminalOutput.write(image, width: 2, height: 1, protocol: :kitty, output: output, env: {}) }

    expect(output.string.scan(/i=(\d+)/).flatten.uniq.length).to eq(2)
  end

  it "prints and returns one line when output is piped" do
    results = []
    expect { results << described_class.show(image) }.to output("#<Tessel::Image 2x1>\n").to_stdout
    expect { results << described_class.play({ frames: [image, image], fps: 12 }) }.to output("#<Hash 2x1 frames=2>\n").to_stdout
    expect { results << described_class.show(42) }.to output("#<Integer>\n").to_stdout
    expect { results << described_class.show_result(image) }.not_to output.to_stdout

    expect(results).to eq(["#<Tessel::Image 2x1>", "#<Hash 2x1 frames=2>", "#<Integer>", "#<Tessel::Image 2x1>"])
  end

  it "keeps escape codes out of the terminals of CI services" do
    output = Class.new(StringIO) { def tty? = true }.new
    write = ->(env) { Inlay::TerminalOutput.write(image, protocol: :kitty, output: output, env: env) }

    expect(Inlay::TerminalOutput.protocol(output: output, env: { "CI" => "true" })).to eq(:none)
    expect(write.call("CI" => "true")).to be(false)
    expect(output.string).to be_empty
    expect(write.call("CI" => "false")).to be(true)
    expect(write.call("CI" => "true", "TERMVAS_PROTOCOL" => "kitty")).to be(true)
  end

  it "prints no summary below an image that it draws" do
    output = Class.new(StringIO) { def tty? = true }.new
    stdout, $stdout = $stdout, output
    stub_const("ENV", { "TERMVAS_PROTOCOL" => "kitty" })
    described_class.show(image)

    expect(output.string).to end_with("\e\\\n")
  ensure
    $stdout = stdout
  end

  it "sends the first animation frame to the terminal and summarizes all frames" do
    allow(Inlay::TerminalOutput).to receive(:write) do |frame, **options|
      expect(frame).to equal(image)
      expect(options[:protocol]).to eq(:kitty)
      true
    end

    expect(Inlay.show({ frames: [image, image], fps: 12 }, protocol: :kitty)).to eq("#<Hash 2x1 frames=2>")
  end

  it "shows the path of a photo upright" do
    skip "needs Tessel 0.4" unless Tessel::Image.method_defined?(:upright)

    Dir.mktmpdir do |directory|
      # A red and a blue pixel side by side, which the Exif data turns by 90 degrees.
      png = Tessel::PNG.encode(Tessel::Image.from_rgba(2, 1, [255, 0, 0, 255, 0, 0, 255, 255].pack("C*")))
      exif = "MM\0*".b + [8, 1, 0x112, 3, 1, 6, 0].pack("NnnnNnn")
      chunk = [exif.bytesize].pack("N") + "eXIf" + exif + [Zlib.crc32("eXIf".b + exif)].pack("N")
      path = File.join(directory, "photo.png")
      File.binwrite(path, png.byteslice(0, 33) + chunk + png.byteslice(33..))

      expect(Inlay::TerminalOutput).to receive(:write) do |image, **|
        expect([image.width, image.height, image[0, 0]]).to eq([1, 2, [255, 0, 0, 255]])
        true
      end
      described_class.show(path)
    end
  end

  it "reads a large JPEG photo at a part of its size, and still names its full size" do
    skip "needs Tessel 0.6" unless Tessel.respond_to?(:size)

    Dir.mktmpdir do |directory|
      jpeg = Tessel::JPEG.encode(Tessel::Image.new(400, 200, fill: "#3366cc"))
      exif = "Exif\0\0MM\0*".b + [8, 1, 0x112, 3, 1, 6, 0].pack("NnnnNnn")
      upright, turned = %w[upright.jpg turned.jpg].map { |name| File.join(directory, name) }
      File.binwrite(upright, jpeg)
      File.binwrite(turned, jpeg.sub("\xFF\xD8".b) { "\xFF\xD8\xFF\xE1".b + [exif.bytesize + 2].pack("n") + exif })
      read = []
      allow(Inlay::TerminalOutput).to receive(:write) { |image, **| read << [image.width, image.height] }

      expect(described_class.show(upright, protocol: :blocks, width: 40)).to eq('#<String "upright.jpg" 400x200>')
      expect(described_class.show(Pathname(turned), protocol: :blocks, width: 20)).to eq('#<Pathname "turned.jpg" 200x400>')
      described_class.show(upright, protocol: :blocks, width: 51)
      expect(read).to eq([[50, 25], [25, 50], [100, 50]])
      expect(described_class.normalize(upright, allow_path: true).image.width).to eq(400)
      described_class.show(upright, protocol: :none)
      expect(read.last).to eq([50, 25])
    end
  end

  it "names the problem with an image path that it cannot show" do
    Dir.mktmpdir do |directory|
      jpeg = File.join(directory, "photo.JPG")
      File.binwrite(jpeg, "\xFF\xD8\xFF\xE0".b)

      expect { described_class.show(File.join(directory, "missing.png")) }.to raise_error(Errno::ENOENT, /missing\.png/)
      # Tessel 0.5 reads JPEG files and calls this one broken.
      expect { described_class.show(jpeg) }.to raise_error(ArgumentError, /JPEG|image format/)
    end
  end

  describe "with the path of a GIF file" do
    let(:frames) { Array.new(2) { Tessel::Image.new(2, 2, fill: "#ff0000") } }

    around do |example|
      Dir.mktmpdir do |directory|
        @path = File.join(directory, "animation.gif")
        File.binwrite(@path, "GIF89a")
        example.run
      end
    end

    before { allow(Inlay::Normalizer).to receive(:require).with("flipbook").and_return(true) }

    it "plays the frames for their own delays" do
      frames = self.frames
      flipbook = Module.new
      flipbook.define_singleton_method(:read_animation) { |_path, **| Flipbook::Animation.new(frames, [0.25, 1]) }
      stub_const("Flipbook", flipbook)
      stub_const("Flipbook::Animation", Struct.new(:frames, :delays))

      expect(Inlay::TerminalOutput).to receive(:play).with(frames, hash_including(delays: [0.25, 1], loops: 2))
      expect(described_class.play(@path, loops: 2)).to eq('#<String "animation.gif" 2x2 frames=2>')
      expect { described_class.show(Pathname(@path)) }.to output("#<Pathname \"animation.gif\" 2x2 frames=2>\n").to_stdout
    end

    it "shows the first frame without the others" do
      frames = self.frames
      flipbook = Module.new
      flipbook.define_singleton_method(:info) { |_path, **| { frames: 300 } }
      flipbook.define_singleton_method(:each_frame) do |_path, **|
        Enumerator.new do |yielder|
          yielder << frames.first
          raise "read more than the first frame"
        end
      end
      stub_const("Flipbook", flipbook)

      expect { described_class.show(@path) }.to output("#<String \"animation.gif\" 2x2 frames=300>\n").to_stdout
      expect { described_class.show([@path, @path]) }.to output("#<Array 6x2>\n").to_stdout
    end

    it "plays the frames with a Flipbook that does not report delays" do
      frames = self.frames
      flipbook = Module.new
      flipbook.define_singleton_method(:read) { |_path, **| frames }
      stub_const("Flipbook", flipbook)

      expect(Inlay::TerminalOutput).to receive(:play).with(frames, hash_including(fps: 10))
      described_class.play(@path)
    end

    it "names Flipbook when it is not installed" do
      allow(Inlay::Normalizer).to receive(:require).with("flipbook").and_raise(LoadError)

      expect { described_class.play(@path) }.to raise_error(Inlay::Error, /gem install flipbook/)
    end
  end

  it "plays animation frames in place and leaves the cursor below them" do
    frames = [[255, 0, 0, 255], [0, 0, 255, 255]].map { |color| Tessel::Image.new(1, 4, fill: color) }
    output = Class.new(StringIO) { def tty? = true }.new
    played = Inlay::TerminalOutput.play(frames, fps: 1000, loops: 2, width: 1, height: 4, protocol: :blocks, output: output, env: {})

    expect(played).to be(true)
    expect(output.string).to start_with("\e[?25l\n\n\e[2A\e7\e8")
    expect(output.string.scan(/48;2;(\d+);0;(\d+)/).each_slice(2).map(&:first)).to eq([%w[255 0], %w[0 255]] * 2)
    expect(output.string).to end_with("\e8\e[1B\r\n\e[?25h")
  end

  it "plays each frame for its own delay" do
    output = Class.new(StringIO) { def tty? = true }.new
    allow(Process).to receive(:clock_gettime).and_return(5.0)
    pauses = []
    allow(Inlay::TerminalOutput).to receive(:sleep) { |seconds| pauses << seconds }

    Inlay::TerminalOutput.play([image, image], delays: [0.25, 1], protocol: :blocks, output: output, env: {})

    expect(pauses).to eq([0.25, 1.25])
  end

  it "restores the cursor when animation playback is interrupted" do
    output = Class.new(StringIO) { def tty? = true }.new
    allow(Inlay::TerminalOutput).to receive(:sleep).and_raise(Interrupt)

    expect do
      Inlay::TerminalOutput.play([image], fps: 1, protocol: :kitty, output: output, env: {})
    end.to raise_error(Interrupt)
    expect(output.string).to end_with("\e[?25h")
  end

  it "summarizes a played animation and rejects still images" do
    expect(described_class.play({ frames: [image, image], fps: 12 })).to eq("#<Hash 2x1 frames=2>")
    expect { described_class.play(image) }.to raise_error(ArgumentError, /frames/)
    expect { described_class.play({ frames: [image], fps: 12 }, loops: 0) }.to raise_error(ArgumentError, /loops/)
  end

  it "provides the optional Kernel helper" do
    require "inlay/kernel"

    expect(inlay(image)).to eq("#<Tessel::Image 2x1>")
  end

  it "adapts optional RBGL buffers only when their classes are loaded" do
    engine = Module.new
    framebuffer_class = Class.new do
      def width = 1
      def height = 1
      def to_rgba_bytes = [1, 2, 3, 4].pack("C*")
    end
    color_class = Struct.new(:r, :g, :b, :a)
    texture_class = Class.new do
      define_method(:width) { 1 }
      define_method(:height) { 1 }
      define_method(:data) { [color_class.new(5, 6, 7, 8)] }
    end
    stub_const("RBGL", Module.new)
    stub_const("RBGL::Engine", engine)
    stub_const("RBGL::Engine::Framebuffer", framebuffer_class)
    stub_const("RBGL::Engine::Texture", texture_class)

    expect(described_class.normalize(framebuffer_class.new).image.bytes.bytes).to eq([1, 2, 3, 4])
    expect(described_class.normalize(texture_class.new).image.bytes.bytes).to eq([5, 6, 7, 8])
  end

  it "renders Glaze shaders and prints the message of a mistake" do
    picture = image
    stub_const("Glaze", Module.new)
    stub_const("Glaze::Definition", Struct.new(:valid))
    runner = Struct.new(:definition) do
      define_method(:render) { |width:, height:| definition.valid ? picture : raise("unknown function foo") }
    end
    stub_const("Glaze::Runners", Module.new)
    stub_const("Glaze::Runners::CPU", runner)

    expect(described_class.show_result(Glaze::Definition.new(true))).to eq("#<Glaze::Definition 2x1>")
    expect { described_class.show_result(Glaze::Definition.new(false)) }.to output("glaze: unknown function foo\n").to_stderr
  end

  it "adapts the results of Gesso, Retouch, and Flipbook when they are loaded" do
    picture = image
    stub_const("Gesso", Module.new)
    stub_const("Gesso::Sketch", Struct.new(:canvas))
    stub_const("Retouch", Module.new)
    stub_const("Retouch::Pipeline", Class.new { define_method(:to_image) { picture } })
    stub_const("Flipbook", Module.new)
    stub_const("Flipbook::Animation", Struct.new(:frames, :delays, :loop))
    animation = Flipbook::Animation.new([image, image], [Rational(1, 10), Rational(1, 2)], true)

    expect(described_class.show(Gesso::Sketch.new(image))).to eq("#<Gesso::Sketch 2x1>")
    expect(described_class.show(Retouch::Pipeline.new)).to eq("#<Retouch::Pipeline 2x1>")
    expect(described_class.show(animation)).to eq("#<Flipbook::Animation 2x1 frames=2>")
    expect(described_class.play(animation)).to eq("#<Flipbook::Animation 2x1 frames=2>")
    expect(described_class.normalize(animation).delays).to eq([Rational(1, 10), Rational(1, 2)])
  end

  it "draws an Inkplot chart without encoding it as PNG" do
    picture = image
    stub_const("Inkplot", Module.new)
    stub_const("Inkplot::Chart", Class.new do
      define_method(:to_inlay) { { svg: "<svg/>", png: -> { raise "encoded" } } }
      define_method(:to_image) { picture }
    end)

    expect(described_class.show(Inkplot::Chart.new)).to eq("#<Inkplot::Chart 2x1>")
    expect(described_class.normalize(Inkplot::Chart.new).svg).to eq("<svg/>")
  end

  it "registers user adapters" do
    klass = Class.new
    adapter = proc { image }

    described_class.register(klass, &adapter)
    expect(described_class.normalize(klass.new).image).to equal(image)
  end

  it "wraps IRB's active inspector and can restore it" do
    require "inlay/irb"
    wrapper = IRB.conf[:INSPECT_MODE]
    original = Inlay::IRBIntegration.original
    output = StringIO.new
    result = wrapper.inspect_value(image, output)

    expect(output.string).to include("#<Tessel::Image 2x1>")
    expect(result).to equal(output)
    expect { described_class.irb_uninstall! }.to change { IRB.conf[:INSPECT_MODE] }.to(original)
    described_class.irb_install!
    expect(described_class.irb_install!).to be(true)
  end

  it "converts a result once at the prompt" do
    require "inlay/irb"
    conversions = 0
    picture = image
    result = Object.new
    result.define_singleton_method(:to_inlay) { conversions += 1; picture }
    output = +""
    Inlay::IRBIntegration.wrapper.inspect_value(result, output, colorize: false)

    expect(output).to eq("#<Object 2x1>")
    expect(conversions).to eq(1)
  end

  it "summarizes images inside arrays and objects at the prompt" do
    require "inlay/irb"
    output = +""
    Inlay::IRBIntegration.wrapper.inspect_value([image, { icon: image }], output, colorize: false)

    expect(output).to eq("[#<Tessel::Image 2x1>, {icon: #<Tessel::Image 2x1>}]").or eq("[#<Tessel::Image 2x1>, {:icon=>#<Tessel::Image 2x1>}]")
  end

  it "summarizes the images of gems that are loaded after the prompt starts" do
    require "inlay/irb"
    require "inlay/pry"
    surface = Class.new { def width = 640; def height = 480 }
    old_printer = Pry.config.print
    Pry.config.print = proc { |output, value, _pry| output << value.inspect }
    Inlay::PryIntegration.install
    stub_const("RBGL::Engine::Framebuffer", surface)
    Inlay::IRBIntegration.wrapper.inspect_value([surface.new], irb = +"", colorize: false)
    stub_const("Gesso::Sketch", Class.new(Object) { def width = 40; def height = 30 })
    Pry.config.print.call(pry = StringIO.new, [Gesso::Sketch.new], Object.new)

    expect(irb).to eq("[#<RBGL::Engine::Framebuffer 640x480>]")
    expect(pry.string).to eq("[#<Gesso::Sketch 40x30>]")
  ensure
    Inlay::PryIntegration.uninstall if defined?(Inlay::PryIntegration)
    Pry.config.print = old_printer if defined?(Pry) && old_printer
  end

  it "runs the wrapped inspector initializer" do
    require "inlay/irb"
    previous = Inlay::IRBIntegration.original
    initialized = false
    original = IRB::Inspector.new(proc { |value| value.inspect }, proc { initialized = true })
    IRB.conf[:INSPECT_MODE] = original

    described_class.irb_install!

    expect(initialized).to be(true)
  ensure
    Inlay::IRBIntegration.uninstall
    IRB.conf[:INSPECT_MODE] = previous
    described_class.irb_install!
  end

  it "stays installed when a session starts after loading" do
    script = 'require "inlay/irb"; IRB.setup(nil, argv: ["-f"]); exit IRB.conf[:INSPECT_MODE].equal?(Inlay::IRBIntegration.wrapper)'

    expect(system(Gem.ruby, "-I#{File.expand_path("../lib", __dir__)}", "-e", script)).to be(true)
  end

  it "prints results in the IRB that Ruby 3.2 to 3.4 include" do
    script = <<~RUBY
      begin
        gem "irb", "< 1.15"
      rescue Gem::MissingSpecError
        exit 2
      end
      require "irb"
      require "inlay/irb"
      IRB.setup(nil, argv: ["-f", "--noprompt"])
      IRB.conf[:RC] = false
      IRB::Irb.new(nil, IRB::StdioInputMethod.new).run
    RUBY
    paths = [File.expand_path("../lib", __dir__), *%w[tessel termvas].map { |name| $LOADED_FEATURES.grep(%r{/#{name}\.rb\z}).first.delete_suffix("/#{name}.rb") }]
    output, status = Bundler.with_unbundled_env do
      Open3.capture2e(Gem.ruby, *paths.map { |path| "-I#{path}" }, "-e", script, stdin_data: "[6 * 7]\nTessel::Image.new(4, 2)\nexit\n")
    end
    skip "no IRB before 1.15 is installed" if status.exitstatus == 2

    expect(output).to include("[42]", "#<Tessel::Image 4x2>")
    expect(output).not_to match(/doesn't support #inspect|error occurred/)
  end

  it "caches the terminal protocol when the IRB integration is installed" do
    require "inlay/irb"
    allow(Inlay::TerminalOutput).to receive(:protocol).and_return(:kitty)
    described_class.irb_install!
    selected = nil
    allow(Inlay::TerminalOutput).to receive(:write) do |_image, **options|
      selected = options[:protocol]
      false
    end

    Inlay::IRBIntegration.wrapper.inspect_value(image, StringIO.new)

    expect(selected).to eq(:kitty)
  ensure
    described_class.irb_install! if defined?(IRB)
  end

  it "passes Pry's configured printer a rendered summary" do
    require "inlay/pry"
    received = []
    old_printer = Pry.config.print
    Pry.config.print = proc { |output, value, _pry| received << value; output << value.to_s }
    Inlay::PryIntegration.install
    output = StringIO.new
    Pry.config.print.call(output, image, Object.new)

    expect(received).to eq(["#<Tessel::Image 2x1>"])
    expect(output.string).to eq("#<Tessel::Image 2x1>")
  ensure
    Inlay::PryIntegration.uninstall if defined?(Inlay::PryIntegration)
    Pry.config.print = old_printer if defined?(Pry) && old_printer
  end

end
