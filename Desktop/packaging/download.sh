#!/bin/bash
# Keep the AppImage runtime and the MinGW headers, import libraries and DLLs pinned.
set -euo pipefail
mkdir -p "$1"
cd "$1"
fetch() {
    local digest="$1" url="$2" name="${2##*/}"
    if [[ ! -f $name ]]; then
        curl --disable -fsSL --retry 3 --max-time 300 --proto '=https' --proto-redir '=https' "$url" -o "$name.part"
        mv "$name.part" "$name"
    fi
    actual=$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$name")
    [[ "$actual" == "$digest" ]] || { echo "Invalid checksum for $name" >&2; exit 1; }
}
fetch 2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d \
    https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64
fetch 427cc57b1be7dc037c4d82cb4809ae34788f5712548aad5d376768b80bbd4bb8 \
    https://github.com/wxWidgets/wxWidgets/releases/download/v3.2.9/wxMSW-3.2.9_gcc1220_x64_Dev.7z
fetch 93efa53e9de79a2b95cfde8872b9fdb36917fb453596bb160664bd6d93856244 \
    https://github.com/wxWidgets/wxWidgets/releases/download/v3.2.9/wxMSW-3.2.9_gcc1220_x64_ReleaseDLL.7z
fetch 581c89747b1253ec7b6392e36f3d3306686f3ccfa04a7e5064a99460fd09c14d \
    https://github.com/wxWidgets/wxWidgets/releases/download/v3.2.9/wxWidgets-3.2.9-headers.7z
