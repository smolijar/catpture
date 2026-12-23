# Catpture on Windows and Linux

## Take a screenshot

Launch Catpture from Start or your application menu. On Windows and X11, press **Ctrl+Shift+A** or click **Capture**. Drag across one or more displays, or press **D** to pick a display. Press **W** to pick a visible window when the desktop provides a list of windows. This crops the visible rectangle, including anything covering the window.

| Action | Control |
| --- | --- |
| Move the selection or a mark | **1** and drag |
| Resize a selection | Drag a handle |
| Pixelate, draw an arrow or draw a box | **2**, **3** or **4** and drag |
| Add or edit text | **T** and click, or double-click a label |
| Change color or thickness | Right-click for colors, scroll to adjust the active brush |
| Undo or redo | **Ctrl+Z** or **Ctrl+Shift+Z** |
| Copy or save | **Enter** or **Ctrl+C** to copy, **Ctrl+S** to save |
| Start or stop recording | **V** starts, the global shortcut stops |
| Cancel | **Esc** |

The editor clips marks at export. Enlarge the selection to reveal the rest. Pixelation may leave sensitive details recognizable.

Reopen Catpture to bring up Settings. You can change the shortcut letter, save folder, history retention, launch on startup, recording limit and pointer visibility. History keeps local copies for 24 hours by default. Choose **Forever** to keep them until deletion or **Off** to stop storing copies. Saved files remain in place.

## Windows

Run the x64 installer. The default destination is `%LOCALAPPDATA%\Programs\Catpture`. The wizard installs for your account and creates a Start menu entry. Windows may show an unknown publisher warning because this preview is unsigned. Check the [release checksums](https://github.com/smolijar/catpture/releases/latest) before running downloaded files.

Quit Catpture and run the next setup to update. To remove it, use **Settings → Apps → Installed apps**. Your preferences and history stay in your profile.

## Linux

The AppImage targets x86_64 desktop systems with GTK 3 and glibc 2.36 or newer.

```sh
chmod +x Catpture-linux-x86_64.AppImage
./Catpture-linux-x86_64.AppImage
```

If FUSE is unavailable, run `./Catpture-linux-x86_64.AppImage --appimage-extract-and-run`. The shell installer puts the AppImage at `~/.local/bin/catpture`. For system package integration on Debian or Ubuntu use the DEB instead. Install a newer DEB the same way, or use `sudo apt remove catpture` to uninstall.

**Wayland** uses the desktop screenshot portal. Install the portal backend for your desktop if the picker is unavailable. Use **Capture** or assign the command `catpture --capture` to a custom keyboard shortcut in desktop settings. For a standalone AppImage, use its absolute path. Pick the screen or window in the system dialog, then drag to crop in Catpture. Global key grabs and video recording are available on X11.

## Recording

The Windows and X11 previews use FFmpeg from your PATH with the libx264 encoder. On Debian or Ubuntu, install `ffmpeg` and restart Catpture. On Windows, install a Windows FFmpeg build with `gdigrab` and add its bin directory to PATH. Screenshots work without FFmpeg.

Recordings in these previews are silent and require a selection without annotations. Catpture stops after five minutes by default. Change the limit to 1–120 minutes in Settings. Stop early using the shortcut, the tray menu or the stop button when there is space outside the recording. Review the first frame, choose MP4 or GIF, scale and quality, then **Prepare** to see the file size. **Play** opens the prepared file in the default player. Copy places a file on the clipboard.

The Mac app has a separate [guide](Guide.md) for recording with annotations, system audio, exact pixel dimensions and automatic updates.
