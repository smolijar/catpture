<p align="center"><img src="Docs/icon.png" alt="Catpture logo" width="96" height="96" /></p>
<h1 align="center">Catpture — Screenshots and screen recordings</h1>
<p align="center">Press <strong>⇧⌘A</strong>, drag a region, then press <strong>Return</strong> to copy or click the camera to record.</p>
<p align="center"><a href="https://github.com/smolijar/catpture/actions/workflows/ci.yml"><img src="https://github.com/smolijar/catpture/actions/workflows/ci.yml/badge.svg" alt="CI and release" /></a></p>

![The capture overlay with annotations, pixelation and the color wheel](Docs/overlay.png)

## Features

- Freeze multiple displays and select a region, a window or an entire screen.
- Add arrows, boxes, text and pixelation. Draw across the crop and resize it to reveal more.
- Copy or save PNGs, MP4s and GIFs. Resize, compress and preview recordings before export.
- Enable **Capture audio** for MP4 to include system sound from other apps, even outside the crop. Audio is off by default. You can remove it in Review. GIFs are silent.
- Reopen local captures from **History**. Keep them for 24 hours by default, keep them forever or turn history off.
- Choose a shortcut, save folder, startup behavior and recording limit. Recordings stop after five minutes by default.

| Capture history | Settings |
| --- | --- |
| <img src="Docs/capture-history.png" alt="Browse and copy recent captures" width="575" /> | <img src="Docs/settings.png" alt="Settings for startup, history, shortcuts and recording" width="315" /> |

| MP4 review | GIF review |
| --- | --- |
| ![Adjust video quality, dimensions and audio](Docs/mp4-review.png) | ![Preview the prepared GIF and its file size](Docs/gif-review.png) |

## Install

[Download the universal DMG](https://github.com/smolijar/catpture/releases/latest/download/Catpture-macos-universal.dmg) for macOS 15+ on Apple Silicon or Intel. Drag Catpture into Applications, or use the [installer](install.sh).

```sh
curl -fsSL https://raw.githubusercontent.com/smolijar/catpture/main/install.sh | sh
```

This preview is self-signed. If macOS blocks the first launch, [review Apple’s instructions](https://support.apple.com/en-us/102445). Allow Catpture under **System Settings → Privacy & Security → Screen & System Audio Recording**.

## Build and test

For the Mac app, use Swift 6.1+ and the macOS 15+ SDK from Xcode or Command Line Tools.

```sh
make test
make app
open dist/Catpture.app
```

On Linux and Windows, `swift test` targets the shared `CaptureCore` library.

[Shortcuts and user guide](Docs/Guide.md) · [Signing and releases](Docs/Distribution.md)
