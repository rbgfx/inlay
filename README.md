# Inlay

Render Ruby graphics where you inspect them. Inlay shows Tessel images, RBGL surfaces, and chart output in terminals, IRB, and Pry.

## Install

```sh
gem install inlay
```

Add `inlay` to your Gemfile. Inlay uses [Tessel](https://github.com/rbgfx/tessel) for images and [Termvas](https://github.com/rbgfx/termvas) for terminal output.

## Use in IRB

Add this to `~/.irbrc`:

```ruby
require "inlay/irb"
```

Now returning an image from a prompt displays it inline and leaves a short summary as the result:

```ruby
image = Tessel.read("brick.png").scale_nearest(64, 64)
image
```

The results of the other rbgfx gems display too: RBGL framebuffers and textures, Inkplot charts, Gesso sketches, Glaze shaders, Retouch pipelines, and the first frame of Flipbook animations.

```ruby
Retouch.open("photo.png").resize("320x").round(12)
```

To look at images while you debug, require it in the script and stop at a breakpoint:

```ruby
require "inlay/irb"

image = render_frame
binding.irb
```

Pry uses the same integration style:

```ruby
require "inlay/pry"
```

## Use in IRuby / Jupyter

Install [IRuby](https://github.com/SciRuby/iruby) 0.8 or newer, then require Inlay after the optional graphics gems you use:

```ruby
require "inkplot" # optional: charts
require "inlay/iruby"

Tessel.read("brick.png")
Inkplot.line(prices, x: :date, y: :close) # when Inkplot is installed
```

IRuby provides PNG for images and both SVG and PNG for charts, with SVG listed first. Animations use an installed Flipbook to produce a GIF data URI; if Flipbook is unavailable, Inlay displays the first frame as PNG. These integrations are opt-in and do not load IRuby, Inkplot, or Flipbook when you only `require "inlay"`.

Inlay uses the terminal protocol selected by Termvas: Kitty, iTerm2, or Sixel. Other terminals show images with colored characters that split into two by two pixels, such as `▚`, and animations with half blocks. Set `TERMVAS_PROTOCOL=blocks` for half blocks everywhere, for example if your font lacks these characters. Image limits use terminal columns and rows; pixel protocols use Termvas cell-size estimates (8 × 16 by default, configurable with `TERMVAS_CELL_WIDTH` and `TERMVAS_CELL_HEIGHT`). Inside tmux and GNU screen, Inlay uses characters unless you set `TERMVAS_PROTOCOL`. Piped output, `TERM=dumb`, `INLAY=off`, and `NO_COLOR` with characters show only the summary. So do the terminals of CI services, which set `CI`, unless you also set `TERMVAS_PROTOCOL`.

## Use in a script

```ruby
require "inlay"

image = Tessel.read("brick.png")
Inlay.show(image, width: 40)
Inlay.config.max_rows = 30
```

Where Inlay cannot draw, for example in a pipe or a CI log, `Inlay.show` and `Inlay.play` print one line instead, such as `#<Tessel::Image 64x64>` or `#<String "brick.png" 64x64>`. Both methods also return this summary.

Images larger than the terminal, such as screenshots, are reduced to fit. Explicit calls also accept the path of a PNG, BMP, PPM, or GIF file, and of a JPEG file with Tessel 0.5 or newer. A missing file or an unsupported image format raises an error:

```ruby
Inlay.show("screenshot.png")
```

Pass an array to see images side by side, for example before and after a change. More than four images are placed in rows. It can hold everything that `Inlay.show` accepts, such as images, charts, and paths:

```ruby
Inlay.show([image, image.flip_horizontal])
Inlay.show(Dir["icons/*.png"].sort)
```

`Inlay.diff` adds a third image that marks the differing pixels, and returns their number and area. It needs the optional [Lookalike](https://github.com/rbgfx/lookalike) gem:

```ruby
Inlay.diff("before.png", "after.png") # => "2340 differing pixels in 120,40,90,26"
```

`Inlay.show` displays the first frame of an animation, and tells the number of frames. `Inlay.play` plays all of them in place:

```ruby
Inlay.play("animation.gif", loops: 3)
Inlay.play({ frames: images, fps: 12 })
```

GIF files need the [Flipbook](https://github.com/rbgfx/flipbook) gem, which also reads APNG files with `Flipbook.read_animation(path)`. An animation from Flipbook keeps the delay of each frame. In a Hash, pass `delays:`, the seconds for each frame, instead of `fps:`.

To install the short `inlay(value)` helper, require `inlay/kernel`. Ordinary strings returned at a prompt are never treated as paths.

Objects can implement `to_inlay` and return a `Tessel::Image`, `{ png: bytes }`, `{ svg: markup, png: -> { bytes } }`, or `{ frames: images, fps: number }` with `delays: seconds` as an alternative to `fps:`. Custom object types can also be registered:

```ruby
Inlay.register(MySurface) { |surface| surface.to_tessel_image }
```

## Configuration

`Inlay.config.enabled` toggles terminal rendering. `max_rows` caps terminal height and `max_pixels` caps the displayed size in pixels. `max_source_pixels` protects against huge files: Inlay does not decode or display a larger source image. It is 33,554,432 by default, enough for an 8K screenshot. A `max_pixels` below its default of 1,048,576 also limits the source unless you set `max_source_pixels`. Small images (up to 32×32) are enlarged with nearest-neighbor scaling; larger images are reduced with alpha-aware area averaging. `background` is the color behind transparent pixels in character and Sixel output (black by default); set it to `"#ffffff"` on a light terminal. Set `INLAY=off` to show summaries instead of images in a process.

## Development

```sh
bundle install
bundle exec rake verify
```

Run `bundle exec rbs -I sig validate` to check the published signatures. The manual terminal and notebook checklist is in [docs/manual-checks.md](docs/manual-checks.md).

## License

MIT
