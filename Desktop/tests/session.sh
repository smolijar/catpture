#!/bin/bash
# This test captures only the disposable Xvfb desktop created by smoke-linux.
set -euo pipefail
export HOME=$(mktemp -d)
export NO_AT_BRIDGE=1 GDK_BACKEND=x11 XDG_SESSION_TYPE=x11
unset WAYLAND_DISPLAY
app="$1"
"$app" --self-test
"$app" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
find_window() { timeout 12 xdotool search --sync --onlyvisible --name "^Catpture $1$" | head -1; }
settings=$(find_window Settings)
xdotool windowfocus "$settings"
xdotool key ctrl+shift+a
overlay=$(find_window Capture)
xdotool windowfocus "$overlay"
xdotool mousemove 160 120 mousedown 1 mousemove --sync 600 400 mouseup 1
xdotool key 3
xdotool mousemove 115 205 mousedown 1 mousemove --sync 390 260 mouseup 1
sleep 0.25
xdotool key Return
sleep 0.5
timeout 6 xclip -selection clipboard -target image/png -out > "$HOME/clip.png"
python3 - "$HOME/clip.png" <<'PY'
from pathlib import Path
import struct,sys
data = Path(sys.argv[1]).read_bytes()
assert data.startswith(b"\x89PNG\r\n\x1a\n")
assert struct.unpack(">II",data[16:24]) == (441,281), struct.unpack(">II",data[16:24])
history = list(Path.home().glob("**/History/Catpture-*.png"))
assert len(history) == 1, history
print("Verified shortcut, multi-step selection, PNG clipboard and default history.")
PY
kill -0 "$pid"
