#!/usr/bin/env bash
# Run a command against a throwaway PipeWire server, never touching the desktop.
#   tests/private-server.sh <command> [args...]
set -euo pipefail

if (($# == 0)); then
  echo "usage: ${0##*/} <command> [args...]" >&2
  exit 2
fi

for dep in pipewire pipewire-pulse wireplumber dbus-run-session pactl; do
  command -v "$dep" >/dev/null 2>&1 || { echo "private-server: missing $dep" >&2; exit 5; }
done

if [[ -z ${AFT_PRIVATE_SERVER_INSIDE:-} ]]; then
  # Keep the path short: Unix sockets are limited to 108 bytes.
  base=${TMPDIR:-${XDG_CACHE_HOME:-$HOME/.cache}}
  mkdir -p "$base"
  dir=$(mktemp -d "$base/aft-pw.XXXXXX")
  chmod 700 "$dir"
  export AFT_PRIVATE_SERVER_INSIDE=1 AFT_PRIVATE_SERVER_DIR=$dir
  export XDG_RUNTIME_DIR=$dir/run XDG_CONFIG_HOME=$dir/cfg XDG_STATE_HOME=$dir/state \
    XDG_CACHE_HOME=$dir/cache XDG_DATA_HOME=$dir/data
  unset PULSE_SERVER PIPEWIRE_REMOTE PIPEWIRE_RUNTIME_DIR PULSE_RUNTIME_PATH
  mkdir -p "$XDG_RUNTIME_DIR" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" \
    "$XDG_DATA_HOME" "$dir/log"
  chmod 700 "$XDG_RUNTIME_DIR" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME"
  self=$(readlink -f "${BASH_SOURCE[0]}")
  exec dbus-run-session -- "$self" "$@"
fi

dir=$AFT_PRIVATE_SERVER_DIR
log=$dir/log
mkdir -p "$XDG_CONFIG_HOME/wireplumber/wireplumber.conf.d"

# Keep WirePlumber away from real audio and camera hardware.
cat >"$XDG_CONFIG_HOME/wireplumber/wireplumber.conf.d/99-private.conf" <<'EOF'
wireplumber.profiles = {
  main = {
    hardware.audio = disabled
    hardware.bluetooth = disabled
    hardware.video-capture = disabled
    monitor.alsa = disabled
    monitor.bluez = disabled
    monitor.v4l2 = disabled
    monitor.libcamera = disabled
  }
}
EOF

pids=()
# shellcheck disable=SC2317,SC2329 # invoked via trap
cleanup() {
  local rc=$? p
  trap - EXIT
  if ((${#pids[@]})); then
    kill "${pids[@]}" 2>/dev/null || true
    for p in "${pids[@]}"; do
      for _ in {1..20}; do kill -0 "$p" 2>/dev/null || break; sleep 0.05; done
      kill -KILL "$p" 2>/dev/null || true
    done
    wait 2>/dev/null || true
  fi
  rm -rf -- "$dir"
  exit "$rc"
}
trap cleanup EXIT

fail() {
  echo "private-server: $*" >&2
  for f in "$log"/*.log; do
    [[ -s $f ]] || continue
    echo "--- ${f##*/} ---" >&2
    cat "$f" >&2
  done
  exit 1
}

pipewire >"$log/pipewire.log" 2>&1 &
pw_pid=$!
pids+=("$pw_pid")

for _ in {1..150}; do
  kill -0 "$pw_pid" 2>/dev/null || fail "pipewire exited during startup"
  [[ -S $XDG_RUNTIME_DIR/pipewire-0 ]] && break
  sleep 0.1
done
[[ -S $XDG_RUNTIME_DIR/pipewire-0 ]] || fail "pipewire did not create its socket"

wireplumber >"$log/wireplumber.log" 2>&1 &
wp_pid=$!
pipewire-pulse >"$log/pipewire-pulse.log" 2>&1 &
pp_pid=$!
pids+=("$wp_pid" "$pp_pid")

ready=0
for _ in {1..150}; do
  for p in "$pw_pid" "$wp_pid" "$pp_pid"; do
    kill -0 "$p" 2>/dev/null || fail "audio server exited during startup"
  done
  if timeout 1 pactl info >/dev/null 2>&1; then ready=1; break; fi
  sleep 0.1
done
((ready)) || fail "PulseAudio compatibility did not come up"

pactl load-module module-null-sink sink_name=speakers >/dev/null ||
  fail "could not create the speakers sink"
# pipewire-pulse has no module-null-source; a remap of the monitor is a quiet virtual source.
pactl load-module module-remap-source source_name=mic master=speakers.monitor >/dev/null ||
  fail "could not create the mic source"
# "Not supported" until WirePlumber is up, which pactl info does not wait for.
ready=0
for _ in {1..150}; do
  if pactl set-default-sink speakers && pactl set-default-source mic &&
    [[ $(pactl get-default-source) == mic ]]; then ready=1; break; fi
  sleep 0.1
done 2>/dev/null
((ready)) || fail "could not set the default devices"

rc=0
"$@" || rc=$?
exit "$rc"
