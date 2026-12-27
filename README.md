# Pith

A Mac app for quick file jobs. Drag a file, hold a key, and drop it on a wheel of options.

<img src="screenshots/wheels.gif" alt="Dragging a file over the Convert, Tools and Actions wheels" width="420">

| Hold | Wheel | Examples |
|---|---|---|
| ⇧ Shift | **Convert** | Images, audio, video, PDFs, documents and subtitles to other formats; extract archives |
| ⌘ Command | **Tools** | Optimise, fit under a file size, crop, downscale, merge, split, remove a background, copy text from an image |
| ⌃ Control | **Actions** | AirDrop, float on screen, copy, move, copy path, open in Terminal |

Everything runs on your Mac, and only when you ask. Results are saved next to the original, which is never overwritten.

## Build

Needs macOS 26 and Xcode's command-line tools.

```sh
./build.sh
open Pith.app
```

Some conversions use Homebrew tools if they are installed. `ffmpeg` covers audio and video:

```sh
brew install ffmpeg pngquant jpegoptim gifsicle ghostscript webp jpeg-xl
```

`./check.sh` runs the conversions and tools on small generated files. It needs the tools above.

The whole app is one Swift file, `Pith.swift`.
