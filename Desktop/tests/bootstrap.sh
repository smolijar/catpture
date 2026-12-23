#!/bin/bash
# Test the public shell installer with a simulated GitHub download.
set -euo pipefail
export HOME=$(mktemp -d)
mkdir -p "$HOME/bin"
export PATH="$HOME/bin:$PATH"
export assets="$PWD/out/assets"
cat > "$HOME/bin/curl" <<'STUB'
#!/bin/sh
set -eu
while [ "$#" -gt 1 ]; do
    if [ "$1" = -o ]; then shift; output=$1; fi
    shift
done
case "$1" in
    */releases/latest) echo 'https://github.com/smolijar/catpture/releases/tag/v0.2.3' ;;
    */releases/download/v0.2.3/*)
        cp "$assets/${1##*/}" "$output"
        if [ "${CORRUPT:-}" = yes ] && [ "${output##*.}" = AppImage ]; then printf x >> "$output"; fi ;;
    *) exit 22 ;;
esac
STUB
chmod 755 "$HOME/bin/curl"
file="$HOME/.local/bin/catpture"
sh install.sh
test -x "$file"
if CORRUPT=yes sh install.sh; then echo 'Accepted corrupt AppImage'; exit 1; fi
cmp "$file" "$assets/Catpture-linux-x86_64.AppImage"
sh install.sh
echo 'keep me' > "$file"
if sh install.sh; then echo 'Overwrote unrelated file'; exit 1; fi
grep -qx 'keep me' "$file"
echo "Verified user installation, updates and rejection of corrupt or unrelated files."
