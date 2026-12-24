# frozen_string_literal: true

require "base64"
require "open3"
require "rbconfig"
require "inlay/iruby"
require "iruby/display"

RSpec.describe Inlay::IRubyIntegration do
  let(:image) { Tessel::Image.from_rgba(1, 1, [255, 0, 0, 255].pack("C*")) }

  it "registers once and renders images as PNG" do
    registry = IRuby::Display::Registry
    renderers = registry.renderer.length

    expect(described_class.install).to be(true)
    expect(registry.renderer.length).to eq(renderers)

    result = IRuby::Display.display(image)
    expect(Base64.decode64(result.fetch("image/png"))).to start_with("\x89PNG\r\n\x1a\n".b)
  end

  it "stores a short summary of images as the plain text" do
    surface = Class.new { def width = 640; def height = 480 }
    stub_const("RBGL::Engine::Framebuffer", surface)
    described_class.install

    expect(IRuby::Display.display(image).fetch("text/plain")).to eq("#<Tessel::Image 1x1>")
    expect([surface.new].inspect).to eq("[#<RBGL::Engine::Framebuffer 640x480>]")
  end

  it "summarizes the images of gems that are loaded after Inlay" do
    stub_const("RBGL::Engine::Framebuffer", Class.new { def width = 640; def height = 480 })

    expect(IRuby::Display.display([RBGL::Engine::Framebuffer.new])).to eq("text/plain" => "[#<RBGL::Engine::Framebuffer 640x480>]")
  end

  it "keeps IRuby's kernel and optional graphics gems out of normal loading" do
    script = <<~RUBY
      require "inlay"
      abort "IRuby loaded by inlay" if defined?(IRuby)
      abort "Inkplot loaded by inlay" if defined?(Inkplot)
      abort "Flipbook loaded by inlay" if defined?(Flipbook)
      require "inlay/iruby"
      abort "IRuby kernel loaded by display integration" if $LOADED_FEATURES.any? { |path| path.include?("iruby/kernel") || path.include?("ffi-rzmq") }
    RUBY
    _output, status = Open3.capture2e(RbConfig.ruby, "-I#{File.expand_path("../lib", __dir__)}", "-e", script)

    expect(status).to be_success, _output
  end

  it "renders Inkplot-style charts as SVG and offers PNG when requested" do
    expected_image = image
    chart_class = Class.new do
      define_method(:to_inlay) { { svg: "<svg>chart</svg>", png: -> { expected_image } } }
    end
    stub_const("Inkplot", Module.new)
    stub_const("Inkplot::Chart", chart_class)
    described_class.install

    chart = chart_class.new
    formats = IRuby::Display.display(chart)
    expect(formats.fetch("image/svg+xml")).to include("<svg>chart</svg>")
    png = formats.fetch("image/png")
    expect(Base64.decode64(png)).to start_with("\x89PNG\r\n\x1a\n".b)
    expect(IRuby::Display.display(chart, format: "image/png").fetch("image/png")).to eq(png)
  end

  it "renders each chart once" do
    renders = 0
    pixel = image
    chart_class = Class.new do
      define_method(:to_inlay) { { svg: "<svg>chart</svg>", png: -> { renders += 1; pixel } } }
    end
    stub_const("Inkplot", Module.new)
    stub_const("Inkplot::Chart", chart_class)
    described_class.install

    expect(IRuby::Display.display(chart_class.new).keys).to eq(%w[image/svg+xml image/png text/plain])
    expect(renders).to eq(1)
  end

  it "displays Flipbook animations as GIF data URIs" do
    writer = Module.new
    allow(writer).to receive(:write) do |path, frames, fps:|
      expect(frames).to eq([image, image])
      expect(fps).to eq(12)
      File.binwrite(path, "GIF89a")
    end
    stub_const("Flipbook", writer)

    formats = IRuby::Display.display({ frames: [image, image], fps: 12 })
    result = formats.fetch("text/html")
    expect(result).to include("data:image/gif;base64,", Base64.strict_encode64("GIF89a"))
  end

  it "keeps the delays of a Flipbook animation" do
    writer = Module.new
    allow(writer).to receive(:write) { |path, _frames, **options| File.binwrite(path, options.inspect) }
    stub_const("Flipbook", writer)
    stub_const("Flipbook::Animation", Struct.new(:frames, :delays, :loop))
    described_class.install

    formats = IRuby::Display.display(Flipbook::Animation.new([image, image], [0.25, 1], true))
    expect(Base64.decode64(formats.fetch("text/html")[/base64,([^"]+)/, 1])).to eq({ delay: [0.25, 1] }.inspect)
    expect(formats).to have_key("image/png")
  end

  it "falls back to the first animation frame when Flipbook is unavailable" do
    result = IRuby::Display.display({ frames: [image, image], fps: 12 }).fetch("image/png")
    expect(Base64.decode64(result)).to start_with("\x89PNG\r\n\x1a\n".b)
  end

  it "keeps chart SVG output when its optional PNG renderer is unavailable" do
    chart_class = Class.new do
      def to_inlay
        { svg: "<svg>chart</svg>", png: -> { raise LoadError, "optional raster dependency missing" } }
      end
    end
    stub_const("Inkplot", Module.new)
    stub_const("Inkplot::Chart", chart_class)
    described_class.install

    formats = IRuby::Display.display(chart_class.new)
    expect(formats.fetch("image/svg+xml")).to eq("<svg>chart</svg>")
    expect(formats).not_to have_key("image/png")
  end
end
