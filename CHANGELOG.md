# Changelog

## [0.9.0] - 2026-12-30

- Show PGM and PBM files, with Tessel 0.7.0 or newer.
- Raise an error for an unknown `protocol:` in `Inlay.play`, as `Inlay.show` does. It showed only the summary.
- Print results in other sessions of IRB and Pry after `irb_uninstall!` and `Inlay::PryIntegration.uninstall`. Every result raised an error there.

## [0.8.0] - 2026-12-28

- Play GIF files with up to 500 million pixels in all frames, such as long screen recordings. The limit was 100 million, or 5 seconds of 1280x720. With Flipbook 0.11.0 or newer, `Inlay.show` reads only the first frame, however long the file is.
- Show images with twice the detail from left to right in terminals without an image protocol, such as Terminal and tmux, with Termvas 0.9.0 or newer. They are drawn with characters that split into two by two pixels, such as `▚`. Set `TERMVAS_PROTOCOL=blocks` for the half blocks of earlier versions. Animations still use half blocks.
- Draw with `TERMVAS_PROTOCOL=quadrants`, which showed only the summary.

## [0.7.1] - 2026-12-26

- Raise an error for an unknown `protocol:` in `Inlay.show`. Outside a terminal, a typing mistake went unnoticed.
- Name the valid values when an option has an unknown one.

## [0.7.0] - 2026-12-26

- Show what differs between two images with `Inlay.diff`, which needs the optional Lookalike gem.
- Show large JPEG files sooner when `Inlay.show` gets their path, by reading them at the size that the terminal needs. A photo of 12 megapixels takes about 0.8 seconds in place of 5.7 with half blocks. Needs a Tessel newer than 0.5.0.
- Show several large JPEG files side by side in the same way. Three photos of 12 megapixels were not drawn at all, because together they exceeded `max_source_pixels`.

## [0.6.0] - 2026-12-25

- Turn photos upright when `Inlay.show` gets their path. Photos from a phone lay on their side. Reading JPEG files needs Tessel 0.5 or newer.

## [0.5.0] - 2026-12-25

- Place more than four images in rows with `Inlay.show(Dir["icons/*.png"])`. They were in one line, so 30 images were reduced to two pixels each in a terminal of 80 columns.

## [0.4.0] - 2026-12-25

- Summarize RBGL framebuffers and textures, Gesso sketches, and Inkplot charts inside arrays, hashes, and objects at the IRB and Pry prompts, as Tessel images already were. A 320x240 framebuffer in a hash printed over 100,000 lines.
- Store a short summary of these objects in Jupyter notebooks also when their gem is loaded after `inlay/iruby`. A 320x240 framebuffer added 3.8 MB to the notebook file.
- Show Glaze shaders as an image in IRB, Pry, and Jupyter notebooks, and print the message of a shader with a mistake. This needs rlsl 1.2.0 or newer.

## [0.3.0] - 2026-12-24

- Show an array of images, charts, or paths side by side with `Inlay.show`, for example to compare a picture before and after a change. It printed only `#<Array>`.
- Print a one-line summary from `Inlay.show` in pipes, logs, and other places without image output, where it printed nothing. If your script prints the return value itself, as in `puts Inlay.show(image)`, remove the `puts` to avoid a second line.
- Print the summary instead of half blocks when a CI service runs the program in a terminal, which filled the log with escape codes. Set `TERMVAS_PROTOCOL` to draw images there.
- Name the file in the summary of a path, as in `#<Pathname "photo.png" 640x480>`.
- Accept the path of a GIF file in `Inlay.show` and `Inlay.play`. This needs Flipbook.
- Raise an error when the path in `Inlay.show("photo.png")` does not exist or has an unsupported format such as JPEG. It returned `#<String>` and showed nothing.
- Display Gesso sketches, Retouch pipelines, and Flipbook animations at the prompt, in notebooks, and with `Inlay.show`. They showed only their inspection.
- Accept `delays:` in place of `fps:` for animations, and play Flipbook animations with their own delays.
- Show Inkplot charts more than twice as fast, without encoding them as PNG first.
- Display images over one megapixel, such as Full HD screenshots, at a reduced size. They showed only a summary, and their paths raised an error. `Inlay.config.max_source_pixels` limits the size of the source.
- Print results in the IRB that Ruby 3.2 to 3.4 include, where every result was replaced by an inspection error.
- Use half blocks inside tmux, where images disappeared when the outer terminal was Kitty, and inside GNU screen, where their encoded bytes filled the screen.
- Display images in `binding.irb` sessions when the script itself requires `inlay/irb`.
- Store a short summary as the plain text of images in Jupyter notebooks. A 1000x1000 image added 10 MB to the notebook file.
- Render images and charts once per notebook result instead of twice.
- Summarize images inside arrays, hashes, and objects at the IRB and Pry prompts instead of listing every pixel byte.
- Fit images to the terminal they are drawn on when standard input is redirected, and stop raising an error when it is a socket.
- Add `Inlay.play` to play animations in the terminal.
- Draw half-block and iTerm2 images at the cursor instead of over the top left of the screen.
- Composite transparent pixels in half-block and Sixel output, and add `Inlay.config.background` to choose the color behind them.
- Load images from path strings, which previously raised an unknown-format error.
- Start Kitty image identifiers at a random number so that a new session does not replace images from an earlier one.
- Reduce images for display several times faster with a Termvas newer than 0.3.1. A color can differ by one level from the slower method.
- Leave room for the result line and the next prompt, which scrolled the top of a full-height image off a 24-row terminal.

## [0.2.2] - 2026-09-26

- Skip empty images in terminal output.
- Reject non-finite animation frame rates.

## [0.2.1] - 2026-09-25

- Fit terminal images to protocol-specific cell dimensions.
- Preserve SVG chart output when optional PNG dependencies are unavailable.

## [0.2.0] - 2026-09-25

- Add terminal image output, `Inlay.show`, normalization, and custom adapters.
- Integrate image display with IRB, Pry, and IRuby, including SVG, PNG, and animated GIF notebook output.

## [0.1.0] - 2026-09-25

Initial release
