#!/bin/sh
# Install the current Mac or Linux release. Screen access stays under user control.
set -eu
releases=https://github.com/smolijar/catpture/releases
archive=Catpture-macos-universal.app.zip
certificate=b9c85679390550f622d65e859b52fb1e69441b5e2f3d648c8676d4fe4339d3f2

fail() { printf 'Catpture: %s\n' "$*" >&2; exit 1; }

download() {
    curl --disable -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 180 --retry 2 "$@"
}

ensure_closed() {
    if [ -e "$target" ]; then
        [ -d "$target" ] && [ ! -L "$target" ] &&
            [ "$(plutil -extract CFBundleIdentifier raw -o - "$target/Contents/Info.plist")" = app.catpture.desktop ] ||
            fail "The destination is not Catpture."
        if pgrep -x Catpture >/dev/null; then
            fail "Quit Catpture before updating."
        else
            [ "$?" -eq 1 ] || fail "Could not check running applications."
        fi
    fi
}

cleanup() {
    status=$?
    trap - EXIT INT TERM HUP
    if [ "$installed" = no ] && [ -d "$stage/previous.app" ]; then
        if [ -e "$target" ] || ! mv "$stage/previous.app" "$target"; then
            printf 'Previous app retained at %s/previous.app\n' "$stage" >&2
            rmdir "$lock"
            exit 1
        fi
    fi
    rm -rf "$stage"
    rmdir "$lock"
    exit "$status"
}

main() {
    directory=/Applications
    if [ "$#" -gt 0 ]; then
        case "$1" in
            --help|-h) echo 'Usage: sh install.sh [--dir /absolute/path]'; return ;;
            --dir) [ "$#" -eq 2 ] || fail 'Expected an absolute install directory.'; directory=$2 ;;
            *) fail 'Usage: sh install.sh [--dir /absolute/path]' ;;
        esac
    fi
    case "$directory" in /*) ;; *) fail 'Expected an absolute install directory.' ;; esac
    platform=$(uname -s)
    case "$platform" in
        Darwin)
            [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || fail 'Catpture requires macOS 15 or later.' ;;
        Linux)
            [ "$(uname -m)" = x86_64 ] || fail 'The Linux AppImage requires x86_64.'
            if [ "$#" -eq 0 ]; then directory="$HOME/.local/bin"; fi
            archive=Catpture-linux-x86_64.AppImage ;;
        *) fail 'Use install.ps1 on Windows. This script supports macOS and Linux.' ;;
    esac
    [ "$(id -u)" != 0 ] || fail "Run as your normal user without sudo."
    mkdir -p "$directory" && [ -w "$directory" ] || fail 'Choose a writable folder with --dir "$HOME/Applications".'
    if [ "$platform" = Linux ]; then target="$directory/catpture"; else target="$directory/Catpture.app"; fi
    [ ! -L "$target" ] || fail 'The destination is a symbolic link.'
    if [ "$platform" = Darwin ]; then
        ensure_closed
    elif [ -e "$target" ]; then
        [ -f "$target" ] && [ -f "$directory/.catpture.sha256" ] &&
            [ "$(sha256sum < "$target" | cut -d' ' -f1)" = "$(cat "$directory/.catpture.sha256")" ] ||
            fail 'Existing catpture was not installed by this script or was modified. Use --dir to choose another folder.'
    fi
    url=$(download --head -o /dev/null -w '%{url_effective}' "$releases/latest")
    tag=${url#"$releases/tag/"}
    printf '%s\n' "$tag" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$' || fail 'No published version found.'
    lock="$directory/.catpture-install.lock"
    mkdir "$lock" || fail 'Another installation may be running.'
    stage=$(mktemp -d "$directory/.catpture-install.XXXXXXXX") || { rmdir "$lock"; fail 'Cannot stage installation.'; }
    installed=no
    trap cleanup EXIT
    trap 'exit 1' INT TERM HUP
    printf 'Downloading Catpture %s…\n' "$tag"
    for file in SHA256SUMS "$archive"; do
        download -o "$stage/$file" "$releases/download/$tag/$file"
    done
    expected=$(awk -v name="$archive" '$2 == name {print $1; n++} END {exit n!=1}' "$stage/SHA256SUMS")
    if [ "$platform" = Linux ]; then
        actual=$(sha256sum < "$stage/$archive")
        [ "$expected" = "${actual%% *}" ] || fail 'Download checksum mismatch.'
        [ "$(od -An -tx1 -N5 "$stage/$archive" | tr -d ' \n')" = 7f454c4602 ] &&
            [ "$(od -An -tx1 -j8 -N3 "$stage/$archive" | tr -d ' \n')" = 414902 ] &&
            [ "$(od -An -tx1 -j18 -N2 "$stage/$archive" | tr -d ' \n')" = 3e00 ] ||
            fail 'Expected an x86_64 AppImage.'
        chmod 755 "$stage/$archive"
        printf '%s\n' "$expected" > "$stage/checksum"
        mv -fT "$stage/$archive" "$target"
        mv -fT "$stage/checksum" "$directory/.catpture.sha256"
        installed=yes
        printf 'Installed Catpture %s. Run "%s" to start.\n' "$tag" "$target"
        return
    fi
    actual=$(shasum -a 256 < "$stage/$archive")
    [ "$expected" = "${actual%% *}" ] || fail 'Download checksum mismatch.'
    unzip -Z1 "$stage/$archive" > "$stage/paths"
    awk '/(^|\/)\.\.(\/|$)|\\/ || !/^(Catpture\.app|__MACOSX)(\/|$)/ {exit 1}' "$stage/paths" ||
        fail 'Archive contains unexpected paths.'
    ditto -x -k "$stage/$archive" "$stage/unpacked"
    app="$stage/unpacked/Catpture.app"
    plist="$app/Contents/Info.plist"
    [ -d "$app" ] && [ ! -L "$app" ] &&
        [ "$(plutil -extract CFBundleIdentifier raw -o - "$plist")" = app.catpture.desktop ] &&
        [ "$(plutil -extract CFBundleShortVersionString raw -o - "$plist")" = "${tag#v}" ] ||
        fail 'Incorrect app or version.'
    codesign --verify --deep --strict --all-architectures "$app" || fail 'Invalid application signature.'
    for arch in arm64 x86_64; do
        codesign -d --arch "$arch" --extract-certificates="$stage/$arch" "$app" 2>/dev/null ||
            fail "Missing $arch signature."
        digest=$(shasum -a 256 < "$stage/${arch}0")
        [ "${digest%% *}" = "$certificate" ] || fail 'Unexpected app signer.'
    done
    ensure_closed
    if [ -e "$target" ]; then mv "$target" "$stage/previous.app"; fi
    mv "$app" "$target"
    installed=yes
    printf 'Installed Catpture %s in %s.\n' "$tag" "$directory"
    printf '%s\n' 'Open Catpture and allow screen recording when you first capture.' \
        'This self-signed preview is not Apple notarized. macOS may require approval in Privacy & Security.'
}

main "$@"
