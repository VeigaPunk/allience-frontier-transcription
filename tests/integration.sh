#!/usr/bin/env bash
# Real audio server test. Loads modules and moves streams on YOUR session:
# it only runs when AFT_INTEGRATION=1.
#   AFT_INTEGRATION=1 tests/integration.sh
# For a throwaway server, run it through tests/private-server.sh:
#   AFT_INTEGRATION=1 tests/private-server.sh tests/integration.sh
set -euo pipefail

if [[ ${AFT_INTEGRATION:-0} != 1 ]]; then
  echo "skip: set AFT_INTEGRATION=1 to run against the real audio server"
  exit 0
fi

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
aft=$here/../bin/aft
tmp=${TMPDIR:-${XDG_CACHE_HOME:-$HOME/.cache}}
mkdir -p "$tmp"
work=$(mktemp -d "$tmp/aft-integration.XXXXXX")
cap_pid=
trap '"$aft" stop >/dev/null 2>&1 || true; [[ -n ${cap_pid:-} ]] && kill "$cap_pid" 2>/dev/null || true; rm -rf "$work"' EXIT
export AFT_NOTIFY=0

for dep in pactl ffmpeg; do command -v "$dep" >/dev/null || { echo "missing $dep" >&2; exit 5; }; done

before=$(pactl get-default-source)
"$aft" status >/dev/null 2>&1 && { echo "aft is already active; stop it first" >&2; exit 1; }

# 6 s 440 Hz tone, loud enough to be unmistakable.
ffmpeg -nostdin -loglevel error -f lavfi -i 'sine=frequency=440:duration=6' -ac 2 "$work/tone.wav"

"$aft" start "$work/tone.wav" --no-move
[[ $(pactl get-default-source) == aft_mic ]] || { echo "FAIL: default source is not aft_mic" >&2; exit 1; }

# Witness: record 2 s from aft_mic.
if command -v parec >/dev/null; then
  timeout 2 parec -d aft_mic --latency-msec=50 --format=s16le --rate=48000 --channels=2 --raw >"$work/cap.raw" || true
elif command -v pw-record >/dev/null; then
  timeout 2 pw-record --target aft_mic --format s16 --rate 48000 --channels 2 "$work/cap.wav" || true
  ffmpeg -nostdin -loglevel error -i "$work/cap.wav" -f s16le "$work/cap.raw"
else
  echo "need parec or pw-record as a witness" >&2; exit 5
fi

peak=$(ffmpeg -nostdin -hide_banner -f s16le -ar 48000 -ac 2 -i "$work/cap.raw" -af volumedetect -f null - 2>&1 |
  sed -n 's/.*max_volume: \(-\{0,1\}[0-9.]*\) dB.*/\1/p')
echo "captured peak: ${peak:-none} dB"
if [[ -z $peak ]] || ! awk -v p="$peak" 'BEGIN {exit !(p > -30)}'; then
  echo "FAIL: capture is silent" >&2; exit 1
fi

"$aft" stop

# Paused: silent but still the default mic. Resumed: audible again.
level() { # peak of 1 s recorded from aft_mic, in whole dB
  timeout 1.5 parec -d aft_mic --latency-msec=50 --format=s16le --rate=48000 --channels=2 --raw >"$work/level.raw" || true
  ffmpeg -nostdin -hide_banner -f s16le -ar 48000 -ac 2 -i "$work/level.raw" -af volumedetect -f null - 2>&1 |
    sed -n 's/.*max_volume: \(-\{0,1\}[0-9]*\).*/\1/p'
}
if command -v parec >/dev/null; then
  "$aft" start "$work/tone.wav" --no-move --loop --volume -6dB --speed 1.5
  "$aft" pause; sleep 1; paused=$(level)
  "$aft" resume; sleep 0.5; resumed=$(level)
  echo "paused: ${paused:-none} dB, resumed: ${resumed:-none} dB"
  [[ -n $paused && $paused -lt -80 ]] || { echo "FAIL: not silent while paused" >&2; exit 1; }
  [[ -n $resumed && $resumed -gt -35 && $resumed -lt -24 ]] || { echo "FAIL: wrong level after resume" >&2; exit 1; }
  "$aft" stop
fi

# Same tone through stdin: the player must really receive the pipe.
"$aft" start - --no-move <"$work/tone.wav"
sleep 1
"$aft" status >/dev/null || { echo "FAIL: stdin playback died" >&2; exit 1; }
"$aft" stop

# Live capture stream: start moves it to aft_mic, stop puts it back.
if command -v parec >/dev/null; then
  source_index() { pactl list short sources | awk -F'\t' -v n="$1" '$2 == n {print $1; exit}'; }
  stream_index() { pactl list short source-outputs | awk -F'\t' -v s="$1" '$1 == s {print $2; exit}'; }
  before_idx=$(source_index "$before")
  [[ -n $before_idx ]] || { echo "FAIL: default source $before not listed" >&2; exit 1; }
  old=$(pactl list short source-outputs | cut -f1 | tr '\n' ' ')
  parec -d "$before" --raw >/dev/null 2>&1 &
  cap_pid=$!
  stream=
  for _ in {1..50}; do
    stream=$(pactl list short source-outputs | awk -F'\t' -v old="$old" '
      BEGIN { n = split(old, a, " "); for (i = 1; i <= n; i++) seen[a[i]] = 1 }
      !($1 in seen) { print $1; exit }')
    [[ -n $stream ]] && break
    sleep 0.1
  done
  [[ -n $stream ]] || { echo "FAIL: parec stream did not appear" >&2; exit 1; }
  [[ $(stream_index "$stream") == "$before_idx" ]] ||
    { echo "FAIL: capture stream not on source $before" >&2; exit 1; }
  "$aft" start "$work/tone.wav"
  mic_idx=$(source_index aft_mic)
  [[ -n $mic_idx && $(stream_index "$stream") == "$mic_idx" ]] ||
    { echo "FAIL: capture stream not moved to aft_mic" >&2; exit 1; }
  "$aft" stop
  [[ $(stream_index "$stream") == "$before_idx" ]] ||
    { echo "FAIL: capture stream not restored to $before" >&2; exit 1; }
  kill "$cap_pid" 2>/dev/null || true
  wait "$cap_pid" 2>/dev/null || true
  cap_pid=
fi

if command -v ffprobe >/dev/null; then
  "$aft" extract "$work/tone.wav" "$work/copy.wav" >/dev/null
  ffprobe -v error -select_streams a:0 -show_entries stream=codec_name \
    -of default=nw=1:nk=1 "$work/copy.wav" | grep -q . ||
    { echo "FAIL: extract produced no audio stream" >&2; exit 1; }
fi

"$aft" doctor >/dev/null || { echo "FAIL: doctor exited nonzero" >&2; exit 1; }

[[ $(pactl get-default-source) == "$before" ]] || { echo "FAIL: default source not restored" >&2; exit 1; }
pactl list short modules | grep -Eq 'sink_name=aft_sink|source_name=aft_mic' && { echo "FAIL: modules left loaded" >&2; exit 1; }
echo "ok - integration"
