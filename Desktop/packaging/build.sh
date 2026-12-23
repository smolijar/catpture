#!/bin/bash
# Called in the Debian build image. Only the output directory needs write access.
set -euo pipefail
version=${1:?pass a semantic version}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ $(dpkg --print-architecture) == amd64 ]]
out="$PWD/out"
mkdir -p "$out"/{assets,win,wx}
Desktop/packaging/download.sh "$out/deps"
python3 Desktop/packaging/resources.py "$out" "$version"

# The resource compiler consumes the same PNG and version as the settings window.
for f in "$out"/deps/*.7z; do
    7z x -y -o"$out/wx" "$f" 'include/*' 'lib/*/mswu/*' 'lib/*/libwxbase32u.a' \
        'lib/*/libwxmsw32u_core.a' 'lib/*/wxbase32u_gcc*.dll' 'lib/*/wxmsw32u_core_gcc*.dll' 'docs/licence.txt' >/dev/null
done
lib="$out/wx/lib/gcc1220_x64_dll"
cxx=x86_64-w64-mingw32-g++-posix
win=(-I"$out" -I"$lib/mswu" -I"$out/wx/include" -DUNICODE -D_UNICODE -D__WXMSW__ -DWXUSINGDLL)
flags=(-std=c++17 -O2 -Wall -Wextra -DNDEBUG)
x86_64-w64-mingw32-windres "${win[@]}" -i "$out/version.rc" -o "$out/resources.o"
"$cxx" "${flags[@]}" "${win[@]}" -mwindows -s Desktop/app/*.cpp "$out/resources.o" \
    -o "$out/win/Catpture.exe" -L"$lib" -lwxmsw32u_core -lwxbase32u -lcomctl32 -lole32 -luuid &
windows=$!
g++ "${flags[@]}" -I"$out" $(wx-config --cxxflags) $(pkg-config --cflags gtk+-3.0 libportal) \
    Desktop/app/*.cpp $(wx-config --libs core,base) $(pkg-config --libs gtk+-3.0 libportal x11) \
    -s -o "$out/catpture"
wait "$windows"

cp "$lib"/{wxmsw32u_core,wxbase32u}_gcc1220_x64.dll "$out/win/"
for dll in libgcc_s_seh-1.dll libstdc++-6.dll libwinpthread-1.dll; do
    cp "$("$cxx" -print-file-name="$dll")" "$out/win/"
done
cp "$out/wx/docs/licence.txt" "$out/win/wxWidgets.txt"
cp /usr/share/doc/mingw-w64-common/copyright "$out/win/MinGW.txt"
cp /usr/share/doc/gcc-mingw-w64-x86-64-posix-runtime/copyright "$out/win/GCC.txt"
makensis -V2 "-DVERSION=$version" "-DOUT=$out" Desktop/packaging/windows.nsi

# Both packages start with the same executable and desktop entry. The Debian
# package uses system libraries, the AppImage carries wxWidgets and libportal.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
base="$work/deb"
install -Dm755 "$out/catpture" "$base/usr/bin/catpture"
install -Dm644 Desktop/packaging/catpture.desktop "$base/usr/share/applications/catpture.desktop"
install -Dm644 Docs/icon.png "$base/usr/share/icons/hicolor/128x128/apps/catpture.png"
mkdir -p "$base/DEBIAN"
cat > "$base/DEBIAN/control" <<CONTROL
Package: catpture
Version: $version
Architecture: amd64
Maintainer: Catpture <24388536+smolijar@users.noreply.github.com>
Section: graphics
Priority: optional
Depends: libc6 (>= 2.36), libstdc++6 (>= 12), libwxgtk3.2-1 | libwxgtk3.2-1t64, libwxbase3.2-1 | libwxbase3.2-1t64, libportal1, libgtk-3-0 | libgtk-3-0t64, libx11-6, libglib2.0-0 (>= 2.74) | libglib2.0-0t64
Recommends: ffmpeg, xdg-desktop-portal
Homepage: https://github.com/smolijar/catpture
Description: Screen capture and annotation tool with local history
 Select a region, annotate it, then copy, save or record it.
CONTROL
dpkg-deb --root-owner-group --build "$base" "$out/assets/Catpture-linux-amd64.deb"

app="$work/Catpture.AppDir"
mkdir -p "$app/usr/lib" "$app/usr/share/doc"
cp -r "$base/usr/bin" "$app/usr"
cp Desktop/packaging/catpture.desktop "$app/"
cp Docs/icon.png "$app/catpture.png"
ln -s catpture.png "$app/.DirIcon"
# Use the host GTK stack. Bundle non-GTK dependencies which vary across desktops.
for file in libwx_gtk3u_core-3.2.so.0 libwx_baseu-3.2.so.0 libportal.so.1 libnotify.so.4 \
    libSM.so.6 libICE.so.6 libXtst.so.6 libpcre2-32.so.0 libjpeg.so.62 libtiff.so.6 \
    libwebp.so.7 libLerc.so.4 libjbig.so.0 libdeflate.so.0; do
    path=/usr/lib/x86_64-linux-gnu/$file
    cp -L "$path" "$app/usr/lib/"
    package=$(dpkg-query -S "$path" | head -1 | cut -d: -f1)
    cp "/usr/share/doc/$package/copyright" "$app/usr/share/doc/$package.txt"
done
cp /usr/share/common-licenses/{LGPL-2,LGPL-2.1,LGPL-3,GPL-2,GPL-3} "$app/usr/share/doc/"
cat > "$app/AppRun" <<'RUN'
#!/bin/sh
set -eu
root=$(dirname "$(readlink -f "$0")")
exec "$root/usr/bin/catpture" "$@"
RUN
chmod 755 "$app/AppRun"
# Set the search path on this binary only so players and FFmpeg use host libraries.
patchelf --force-rpath --set-rpath '$ORIGIN/../lib' "$app/usr/bin/catpture"
image="$out/assets/Catpture-linux-x86_64.AppImage"
runtime="$out/deps/runtime-x86_64"
mksquashfs "$app" "$work/fs" -comp zstd -all-root -noappend -processors 2 -no-progress >/dev/null
cat "$runtime" "$work/fs" > "$image"
chmod 755 "$image"
file "$out"/assets/*
(cd "$out/assets" && sha256sum Catpture-* > SHA256SUMS)
printf '%s\n' "$version" > "$out/assets/version.txt"
