<p align="center"><img src="Docs/icon.png" alt="Catpture logo" width="96" height="96" /></p>
<h1 align="center">Catpture — Screenshots and screen recordings</h1>
<p align="center">Press <strong>Ctrl+Shift+A</strong> on Windows or X11, or <strong>⇧⌘A</strong> on Mac. Drag a region and press <strong>Enter</strong> to copy.</p>
<p align="center"><a href="https://github.com/smolijar/catpture/actions/workflows/ci.yml"><img src="https://github.com/smolijar/catpture/actions/workflows/ci.yml/badge.svg" alt="CI and release" /></a></p>

![The capture overlay with annotations, pixelation and the color wheel](Docs/overlay.png)

## Features

- Freeze multiple displays and select a region, a window or an entire screen.
- Add arrows, boxes, text and pixelation. Draw across the crop and resize it to reveal more.
- Copy or save PNGs, MP4s and GIFs. Resize, compress and preview recordings before export.
- On Mac, enable **Capture audio** for MP4 to include system sound from other apps, even outside the crop. Audio is off by default. You can remove it in Review. GIFs are silent.
- Reopen local captures from **History**. Keep them for 24 hours by default, keep them forever or turn history off.
- Choose a shortcut, save folder, startup behavior and recording limit. Recordings stop after five minutes by default.

| Capture history | Settings |
| --- | --- |
| <img src="Docs/capture-history.png" alt="Browse and copy recent captures" width="575" /> | <img src="Docs/settings.png" alt="Settings for startup, history, shortcuts and recording" width="315" /> |

| MP4 review | GIF review |
| --- | --- |
| ![Adjust video quality, dimensions and audio](Docs/mp4-review.png) | ![Preview the prepared GIF and its file size](Docs/gif-review.png) |

## Install

| Platform | Download | Installation |
| --- | --- | --- |
| macOS 15+ · Apple Silicon or Intel | [Universal DMG](https://github.com/smolijar/catpture/releases/latest/download/Catpture-macos-universal.dmg) | Drag Catpture into Applications. |
| Windows 10/11 · x64 | [Setup EXE](https://github.com/smolijar/catpture/releases/latest/download/Catpture-windows-x64-setup.exe) | Run the wizard, then open Catpture from Start. |
| Linux · x86_64 | [AppImage](https://github.com/smolijar/catpture/releases/latest/download/Catpture-linux-x86_64.AppImage) | Make the file executable and run it. |
| Debian 12+ or Ubuntu 24.04+ · amd64 | [DEB package](https://github.com/smolijar/catpture/releases/latest/download/Catpture-linux-amd64.deb) | Run `sudo apt install ./Catpture-linux-amd64.deb` in your download folder. |

The screenshots show the Mac interface. The Windows and Linux previews have native controls. Recording on Windows and X11 requires FFmpeg with libx264. Wayland uses the system screenshot picker. [Platform differences and setup](Docs/Desktop.md)

The Windows installer is unsigned. The Mac app is self-signed and may need [first-launch approval](https://support.apple.com/en-us/102445). Allow screen recording in **Privacy & Security** on Mac.

### Terminal installers

On macOS or Linux, review [install.sh](install.sh) or run it to install into `/Applications` or `~/.local/bin`.

```sh
curl -fsSL https://raw.githubusercontent.com/smolijar/catpture/main/install.sh | sh
```

On Windows, [install.ps1](install.ps1) checks the download and opens the setup wizard.

```powershell
$script = curl.exe -fsSL https://raw.githubusercontent.com/smolijar/catpture/main/install.ps1
if ($LASTEXITCODE -eq 0) { & ([scriptblock]::Create(($script -join "`n"))) }
```

## Build and test

- **Mac** · With Swift 6.1+ and the macOS 15+ SDK, run `make test` and `make app`. Open `dist/Catpture.app`.
- **Windows and Linux** · With Docker, Python 3, Bash and curl, run `make desktop`. The build tests the Linux packages on a virtual display and writes all three installers to `dist/desktop/`. CI tests the Windows setup on Windows.

[Mac guide](Docs/Guide.md) · [Windows and Linux guide](Docs/Desktop.md) · [Signing and releases](Docs/Distribution.md)
