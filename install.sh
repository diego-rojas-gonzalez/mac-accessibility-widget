#!/bin/sh
# Builds the app, installs it for this user and adds the `trackpad` command. It never asks for an
# administrator password. APPS and BIN change where things go.
set -eu
cd "$(dirname "$0")"
APPS="${APPS:-${HOME:?}/Applications}"
BIN="${BIN:-${HOME:?}/.local/bin}"
N="Mac Accessibility Widget.app"
E="$APPS/$N/Contents/Library/LoginItems/TrackpadInverter.app/Contents/MacOS/TrackpadInverter"
fail() { echo "$1" >&2; exit 1; }

[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || fail "You need macOS 14 or later."
[ "$(uname -m)" = arm64 ] || fail "You need a Mac with Apple Silicon."
xcode-select -p >/dev/null 2>&1 || fail "Install the Xcode command line tools first: xcode-select --install"
[ ! -e "$BIN/trackpad" ] || grep -q TRACKPAD_COMMAND "$BIN/trackpad" || fail "$BIN/trackpad belongs to something else. Choose another folder with BIN=..."

echo "Building..."
S="$(mktemp -d)"
trap 'rm -rf "${S:?}"' EXIT
{ ./build.sh && ./visual/build.sh; } >"$S/log" 2>&1 || { cat "$S/log" >&2; fail "It did not build. Nothing was installed."; }
cp -R "visual/$N" "$S/"
mkdir -p "$S/$N/Contents/Library/LoginItems"
cp -R TrackpadInverter.app "$S/$N/Contents/Library/LoginItems/"
codesign --force --sign - "$S/$N" 2>/dev/null
codesign --verify --deep --strict "$S/$N"

echo "Installing in $APPS..."
"$S/$N/Contents/Library/LoginItems/TrackpadInverter.app/Contents/MacOS/TrackpadInverter" quit || fail "Quit Mac Accessibility Widget and try again."
mkdir -p "$APPS" "$BIN"
rm -rf "${APPS:?}/${N:?}"
mv "$S/$N" "$APPS/"
printf '#!/bin/sh\nTRACKPAD_COMMAND="$0" exec "%s" "${@:-help}"\n' "$E" >"$BIN/trackpad"
chmod +x "$BIN/trackpad"

"$E" start || true
open "$APPS/$N"
echo "Done. Try: trackpad status"
case ":$PATH:" in
    *":$BIN:"*) ;;
    *) echo "To use the command, add this line to ~/.zshrc and open a new terminal:"
       echo "  export PATH=\"$BIN:\$PATH\"" ;;
esac
