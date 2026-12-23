#!/bin/bash
# Called only in the throwaway build container.
set -euo pipefail
version=${1:?pass a semantic version}
source="$PWD/Desktop/tests"
assets="$PWD/out/assets"
(cd "$assets" && sha256sum --check SHA256SUMS)
runuser -u nobody -- bash Desktop/tests/bootstrap.sh
deb="$assets/Catpture-linux-amd64.deb"
image="$assets/Catpture-linux-x86_64.AppImage"
test "$(dpkg-deb -f "$deb" Version)" = "$version"
test "$(dpkg-deb -f "$deb" Architecture)" = amd64
test "$(dpkg-deb -f "$deb" Package)" = catpture
dpkg --install "$deb"
# Xvfb has no access to the user's displays. The test clipboard is local to it.
export DISPLAY=:112
Xvfb "$DISPLAY" -ac -screen 0 1280x900x24 -nolisten tcp &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
for i in {1..100}; do
    if xdotool getdisplaygeometry >/dev/null 2>&1; then break; fi
    sleep 0.1
done
timeout 50 dbus-run-session -- bash "$source/session.sh" /usr/bin/catpture
dpkg --remove catpture
test ! -e /usr/bin/catpture
temp=$(mktemp -d)
cd "$temp"
"$image" --appimage-extract >/dev/null
test -x squashfs-root/AppRun
test -f squashfs-root/catpture.desktop
ldd squashfs-root/usr/bin/catpture > deps
grep 'libwx_gtk3u_core.*squashfs-root' deps
if grep 'not found' deps; then exit 1; fi
timeout 50 dbus-run-session -- bash "$source/session.sh" "$temp/squashfs-root/AppRun"
HOME="$temp" timeout 30 "$image" --appimage-extract-and-run --self-test
echo "Installed, ran and removed the DEB. AppImage extraction, launch and rendering passed."
