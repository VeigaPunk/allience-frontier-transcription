#!/bin/sh
# Install or remove aft. Never touches keybindings or desktop config.
#   ./install.sh                     install to ~/.local/bin/aft
#   PREFIX=/usr/local ./install.sh   install to /usr/local/bin/aft
#   ./install.sh --uninstall         remove it again
#
# Options (each at most once):
#   -u, --uninstall   remove the installed copy, keep the config
#   --check           report status without writing
#   --dry-run         show what would happen without writing
#   -h, --help        show this help
#
# Exit codes:
#   0  installed, updated, up to date, removed, or --check reports current
#   1  refused a foreign file, or --check reports not installed/outdated/foreign
#   2  bad usage
set -eu

uninstall=0
check_only=0
dry_run=0
help=0

usage_error() { echo "$1" >&2; exit 2; }
for arg in "$@"; do
  case $arg in
    -u | --uninstall) seen=$uninstall uninstall=1 ;;
    --check) seen=$check_only check_only=1 ;;
    --dry-run) seen=$dry_run dry_run=1 ;;
    -h | --help) seen=$help help=1 ;;
    -*) usage_error "unknown option: $arg" ;;
    *) usage_error "unexpected argument: $arg" ;;
  esac
  [ "$seen" -eq 0 ] || usage_error "repeated option: $arg"
done
if [ "$check_only" -eq 1 ] && [ $((uninstall + dry_run)) -gt 0 ]; then
  usage_error "--check cannot be combined with another action"
fi

if [ "$help" -eq 1 ]; then
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
  exit 0
fi

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
prefix=${PREFIX:-$HOME/.local}
bindir=${BINDIR:-$prefix/bin}
target=$bindir/aft
# Ownership marker: every version of aft carries this as its second line.
repo_line=$(sed -n '2p' "$here/bin/aft")

exists=0
ours=0
if [ -e "$target" ] || [ -L "$target" ]; then
  exists=1
  if [ -f "$target" ]; then
    line=$(sed -n '2p' "$target" 2>/dev/null) || line=
    if [ "$line" = "$repo_line" ]; then ours=1; fi
  fi
fi

current=0
if [ "$ours" -eq 1 ] && [ -x "$target" ] && cmp -s "$here/bin/aft" "$target"; then
  current=1
fi

if [ "$check_only" -eq 1 ]; then
  if [ "$exists" -eq 0 ]; then
    echo "not installed: $target"
    exit 1
  elif [ "$ours" -eq 0 ]; then
    echo "foreign file: $target"
    exit 1
  elif [ "$current" -eq 1 ]; then
    echo "up to date: $target"
    exit 0
  else
    echo "outdated: $target"
    exit 1
  fi
fi

if [ "$uninstall" -eq 1 ]; then
  if [ "$exists" -eq 1 ] && [ "$ours" -eq 0 ]; then
    echo "refusing to remove $target: it was not installed by aft" >&2
    exit 1
  fi
  if [ "$dry_run" -eq 1 ]; then
    if [ "$exists" -eq 1 ]; then echo "would remove $target"; else echo "not installed: $target"; fi
    exit 0
  fi
  if [ "$exists" -eq 1 ]; then
    rm -f -- "$target"
    echo "removed $target"
  else
    echo "not installed: $target"
  fi
  echo "config (${XDG_CONFIG_HOME:-$HOME/.config}/aft) left in place"
  exit 0
fi

if [ "$exists" -eq 1 ] && [ "$ours" -eq 0 ]; then
  echo "refusing to replace $target: it was not installed by aft" >&2
  exit 1
fi

if [ "$dry_run" -eq 1 ]; then
  if [ "$current" -eq 1 ]; then
    echo "up to date: $target"
  elif [ "$exists" -eq 1 ]; then
    echo "would update $target"
  else
    echo "would install $target"
  fi
  exit 0
fi

missing=
for dep in pactl ffmpeg flock; do
  command -v "$dep" >/dev/null 2>&1 || missing="${missing:+$missing }$dep"
done
if [ -n "$missing" ]; then
  echo "warning: missing required tools: $missing" >&2
  echo "  Debian/Ubuntu: sudo apt install pulseaudio-utils ffmpeg util-linux" >&2
  echo "  Arch:          sudo pacman -S libpulse ffmpeg util-linux" >&2
  echo "  Fedora:        sudo dnf install pulseaudio-utils ffmpeg util-linux" >&2
fi
command -v yt-dlp >/dev/null 2>&1 || echo "note: install yt-dlp to play web page URLs" >&2

if [ "$current" -eq 1 ]; then
  echo "up to date: $target"
  exit 0
fi

tmp=
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f -- "$tmp"
    tmp=
  fi
}
trap cleanup EXIT
trap 'cleanup; exit 1' HUP INT TERM

mkdir -p -- "$bindir"
tmp=$(mktemp "$bindir/.aft.XXXXXX")
cp -- "$here/bin/aft" "$tmp"
chmod 755 "$tmp"
mv -f -- "$tmp" "$target"
tmp=

if [ "$exists" -eq 1 ]; then
  echo "updated $target"
else
  echo "installed $target"
fi
case ":$PATH:" in *":$bindir:"*) ;; *) echo "note: $bindir is not on your PATH" >&2 ;; esac
echo "bind a key to 'aft toggle' — see integrations/ for your desktop"
