#!/usr/bin/env bash
# Real audio server test. Loads modules and moves streams on YOUR session:
# it only runs when AFT_INTEGRATION=1.
#   AFT_INTEGRATION=1 tests/integration.sh
set -euo pipefail

if [[ ${AFT_INTEGRATION:-0} != 1 ]]; then
  echo "skip: set AFT_INTEGRATION=1 to run against the real audio server"
  exit 0
fi

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
aft=$here/../bin/aft
work=$(mktemp -d "${TMPDIR:-/tmp}/aft-integration.XXXXXX")
trap '"$aft" stop >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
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
[[ $(pactl get-default-source) == "$before" ]] || { echo "FAIL: default source not restored" >&2; exit 1; }
pactl list short modules | grep -Eq 'sink_name=aft_sink|source_name=aft_mic' && { echo "FAIL: modules left loaded" >&2; exit 1; }
echo "ok - integration"
