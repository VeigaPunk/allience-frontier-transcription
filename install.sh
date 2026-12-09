#!/usr/bin/env bash
# Install or remove aft. Never touches keybindings or desktop config.
#   ./install.sh                 install to ~/.local/bin/aft
#   PREFIX=/usr/local ./install.sh   install to /usr/local/bin/aft
#   ./install.sh --uninstall     remove it again
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
prefix=${PREFIX:-$HOME/.local}
bindir=${BINDIR:-$prefix/bin}
target=$bindir/aft

case ${1:-} in
  -u | --uninstall)
    if [[ -e $target ]]; then rm -f -- "$target"; echo "removed $target"; else echo "not installed: $target"; fi
    echo "config (${XDG_CONFIG_HOME:-$HOME/.config}/aft) left in place"
    exit 0 ;;
  -h | --help) sed -n '2,5s/^# \{0,1\}//p' "$0"; exit 0 ;;
  "") ;;
  *) echo "unknown option: $1" >&2; exit 2 ;;
esac

missing=()
for dep in pactl ffmpeg flock; do command -v "$dep" >/dev/null 2>&1 || missing+=("$dep"); done
if ((${#missing[@]})); then
  echo "warning: missing required tools: ${missing[*]}" >&2
  echo "  Debian/Ubuntu: sudo apt install pulseaudio-utils ffmpeg util-linux" >&2
  echo "  Arch:          sudo pacman -S libpulse ffmpeg util-linux" >&2
  echo "  Fedora:        sudo dnf install pulseaudio-utils ffmpeg util-linux" >&2
fi
command -v yt-dlp >/dev/null 2>&1 || echo "note: install yt-dlp to play web page URLs" >&2

install -Dm755 "$here/bin/aft" "$target"
echo "installed $target"
case ":$PATH:" in *":$bindir:"*) ;; *) echo "note: $bindir is not on your PATH" >&2 ;; esac
echo "bind a key to 'aft toggle' — see integrations/ for your desktop"
