<p align="center"><img src="Docs/icon.png" alt="Catpture aperture cat" width="96" height="96" /></p>
<h1 align="center">Catpture — Screenshots and recordings for macOS</h1>
<p align="center">Press <strong>⇧⌘A</strong>, drag a region, then press <strong>Return</strong> to copy it. Capture and editing work offline.</p>
<p align="center"><a href="https://github.com/smolijar/catpture/actions/workflows/ci.yml"><img src="https://github.com/smolijar/catpture/actions/workflows/ci.yml/badge.svg" alt="CI and release" /></a></p>

![Catpture’s real overlay on a generated test pattern](Docs/overlay.png)

## Install

**macOS 15 or newer · Apple Silicon and Intel**

[Download the universal DMG](https://github.com/smolijar/catpture/releases/latest/download/Catpture-macos-universal.dmg) and drag Catpture into Applications. [Release notes and checksums](https://github.com/smolijar/catpture/releases/latest)

Alternatively, review the [installer](install.sh) and run it in Terminal to install the latest release into `/Applications`. Quit Catpture before replacing an existing copy.

```sh
curl -fsSL https://raw.githubusercontent.com/smolijar/catpture/main/install.sh | sh
```

**First launch.** This preview is self-signed and has not been notarized by Apple. If macOS cannot verify the developer, [review Apple's guidance](https://support.apple.com/en-us/102445). If you trust the download, choose **Open Anyway** under **System Settings → Privacy & Security** after trying to open Catpture. Managed Macs may restrict this option.

**Screen access.** Choose **Capture** to let macOS check access. To freeze all displays, enable Catpture in **System Settings → Privacy & Security → Screen & System Audio Recording** and relaunch if macOS asks. The cat icon in the menu bar opens Settings and the capture folder. Close Settings to leave the app running.

**Updates.** Releases check GitHub for signed updates with Sparkle. Use **Check for Updates…** in the menu bar or turn off **Automatically Check for Updates**. Your screenshots and recordings stay local. See [distribution and verification](Docs/Distribution.md).

Catpture always attempts the requested capture through ScreenCaptureKit. If macOS denies access, **Choose Display…** opens Apple’s sharing picker for a single display. This option is available on macOS 15.2 or newer and on single-display setups with macOS 15.0–15.1. In that mode use the shortcut or menu bar to stop recording. The floating panel is hidden to keep it out of the selected display.

The shortcut can be changed by clicking the keys in Settings and pressing a combination with ⌘, ⌥ or ⌃ plus a letter or number. If another app owns a shortcut, Catpture reports the conflict and keeps the previous shortcut when available.

## Capture

| Action | Control |
| --- | --- |
| Freeze all displays or cancel the overlay | ⇧⌘A |
| Choose an area | Drag across one or more screens |
| Choose a monitor or app window | **D** for Screen or **W** for Window, then hover and click or press Return |
| Move the crop | **1** and drag empty space, or hold Space and drag |
| Resize | Drag a handle |
| Select, move or remove an object | **1**, then click or drag an annotation. Delete removes the selected object |
| Pixelate, draw an arrow or draw a box | **2**, **3** or **4**, then drag |
| Add a text label | **T**, then click to place the text. Return applies the text and Esc cancels the edit |
| Edit a text label | Double-click it with Select |
| Adjust block size, stroke width or text size | Scroll with the tool active |
| Choose a marker | Click the color dot, right-click, two-finger tap or double-click the canvas to open the color wheel |
| Constrain an arrow to 45° increments | Hold Shift while drawing |
| Undo / redo | ⌘Z / ⇧⌘Z |
| Copy PNG | Return or ⌘C |
| Save PNG / choose a file | ⌘S / ⇧⌘S |
| Record a video or GIF | Click the camera or press **V**. **G** preselects GIF in Review |
| Cancel | Esc |

Screen and Window set an editable crop. Window uses the bounds of the topmost app window under the pointer. The image includes anything covering that rectangle on the frozen desktop. Press Esc to return to the previous crop.

With a drawing tool active, you can start or end an annotation outside the crop. Only the part inside the crop appears in the preview and export. Move or expand the crop to reveal the rest. To start over, press **1** for Select and drag a new area outside the current crop. This clears the old annotations.

Arrows start in magenta. Click the color swatch to change it. The first pixelation swatch keeps the original colors. Pixelation is a visual effect and can leave details recognizable. Avoid relying on it to conceal sensitive information.

The default save folder is `~/Pictures/Catpture`.

## Capture history

Open **Capture History** from the menu bar or the clock button in Settings to preview, copy, save or remove past captures. Catpture keeps a local copy of each successfully copied or saved PNG, MP4 and GIF in `~/Library/Application Support/Catpture/History`. Cancelled captures and discarded recordings stay out of history.

**Keep history** defaults to **24 hours**. Expired items are removed as they age out, on wake and on launch. **Forever** keeps them until you delete them. **Off** stops saving and asks before clearing existing history. History cleanup leaves separately saved files and the current clipboard alone.

### Capture timing

The shortcut requests a fresh frame from every display. Once ScreenCaptureKit can exclude Catpture from the result, the selection panels open immediately and accept a drag while the frames arrive. Moving content can briefly continue changing before it freezes, especially on the first capture. If the exclusion is unavailable or you use the system picker, the panels wait for the snapshot. Catpture reuses display filters until sleep or a display change. No capture stream runs between shots.

The app prepares a PNG in memory after a completed selection or edit. Copy hides the panels, then makes the PNG available on the clipboard. If you paste while encoding is still in progress, macOS can request the pending image. Cancelling leaves the clipboard unchanged.

## Record and export

1. Select the area first. Existing annotations stay in the recording. The overlay disappears and the selected region becomes live again.
2. Stop with the floating stop button, the menu bar or the global shortcut. The default hard stop is **5 minutes**. Set 1–120 minutes in Settings before recording. Sleep and display changes also stop capture.
3. Review the clip. Choose MP4 or GIF, a scale or exact width or height, and quality. Dimensions keep the source aspect ratio and round down to even pixels. **Original** uses the existing MP4 without re-encoding.
4. Use **Prepare** for resized, compressed or GIF output. The preview switches to the actual export and shows the file size. GIF quality changes the maximum frame rate. Choose **Copy** or **Save**. Discarding or closing Review removes its temporary recording.

For the recording limit, width and height, click to type, drag vertically or scroll. Hold Shift for larger steps.

Copy offers a temporary file URL and the encoded media on the macOS pasteboard. The receiving app decides which formats it accepts. The file remains available when Review closes, even with history off. Catpture cleans up replaced clipboard files on ownership changes and checks again during app activity and on launch.

Recordings are silent H.264 video at up to 30 fps. To bound encoder work, the longest side is capped at 4096 pixels and total area at 4096 × 2160 pixels. Small regions need at least 16 pixels per side. GIF starts at up to 960 pixels on its longest side. No cloud services, bundled video runtimes or external encoders are required.

## Why this stack

The priority order was native macOS behavior, low idle work, short paths for the most common captures, then portability. This is a design choice. No comparative runtime benchmarks were run.

| Candidate | Strength for this app | Cost for the first version |
| --- | --- | --- |
| Swift, AppKit, SwiftUI | Direct access to windows, shortcuts, display buffers and the system video encoder. The local toolchain can build the whole app. | Desktop integration and UI will need separate implementations for Windows and Linux. |
| C++ and Qt | More sharing of widgets, drawing and application structure across desktops. | The macOS capture and recording path would still require native integration and a Qt build and distribution setup. |
| Rust and Tauri | Shared settings and review UI, with a Rust core. | Native display capture and encoding plus a webview bridge. High-frequency overlay drawing would need a careful boundary. |

AppKit manages one frozen window per display. ScreenCaptureKit takes snapshots concurrently and supplies live cropped buffers during recording. A single-display unmarked crop can skip image compositing. A plain recording passes original buffers directly to AVFoundation. For spanning selections or marks, Core Image composites the latest buffer from each intersecting display. GIF export uses ImageIO and holds one encoded frame pending to preserve static intervals.

- `CaptureCore` contains the desktop geometry, selection gestures, annotations, marker state and media sizing. Its package target has no AppKit dependency.
- `CaptureKit` contains the macOS capture, drawing, compositor and encoding code.
- `Catpture` contains the status item, global Carbon hotkey, AppKit overlay, SwiftUI windows and file handling.

Only macOS has an app target. The manifest exposes the core and its tests on other platforms. Windows and Linux builds of that core have not been verified. A port needs a desktop shell, global shortcut registration, capture permission flow, screen back end, renderer and codecs.

## Build and test

Use Swift 6.1 or later and the macOS 15 SDK or later, from Xcode or Command Line Tools. Local builds target the current Mac and omit Sparkle, so development requires no package downloads.

```sh
make test
make app
open dist/Catpture.app
```

`make run` combines the last two steps. Quit an older running build before replacing it. The build uses `CODE_SIGN_IDENTITY` if set, then the certificate fingerprint in the git-ignored `.catpture-signing-identity` file. Without either it uses an ad hoc signature. macOS can lose track of screen access when that signature changes. See [Apple’s explanation of code identity](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/).

For repeated local builds without an Apple development certificate, run `./Scripts/create-local-identity` once before `make app`. This opt-in script creates or reuses the **Catpture Local Development** signing identity in your login keychain and saves its public fingerprint in this checkout. It leaves system trust and screen permissions unchanged. The local certificate is for development on your own Mac.

If macOS denies capture while already showing Catpture enabled, quit Catpture from its menu bar icon. In the macOS recording pane, remove the old Catpture entry and add the current `dist/Catpture.app` using the plus button. Enable it and open the new build.

The test suite uses generated pixels and offscreen windows. It checks preflight mismatches, permission denials, retry behavior, display seams and orientation, early drags, annotation history and rendering, toolbar placement, immediate paste, PNG output, video timing, MP4 resizing, GIF decoding and temporary file cleanup. Tests use the Mac’s GUI and media services and private test pasteboards. They never capture the desktop or modify the system clipboard. Set `CATPTURE_PREVIEWS="$PWD/.build/previews" make test` to export the offscreen UI fixtures.

To profile a local build, quit Catpture and run `dist/Catpture.app/Contents/MacOS/Catpture --timings` in Terminal. Catpture logs elapsed milliseconds for opening the panels, receiving fresh pixels, dismissing the overlay and writing the clipboard. Window timing measures AppKit calls, so it excludes physical display refresh. Timing messages contain no screen contents or window titles.
