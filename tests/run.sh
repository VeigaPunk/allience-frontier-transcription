#!/usr/bin/env bash
# Hermetic tests: mocked pactl/ffmpeg on PATH, no audio server touched.
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
aft=$here/../bin/aft
scratch=$(mktemp -d "${TMPDIR:-/tmp}/aft-tests.XXXXXX")
trap 'pkill -f "$scratch" 2>/dev/null; rm -rf "$scratch"' EXIT

current=""

setup() {
  local t=$scratch/$1
  mkdir -p "$t/pa" "$t/run" "$t/cfg/aft"
  export MOCK_PA=$t/pa XDG_RUNTIME_DIR=$t/run XDG_CONFIG_HOME=$t/cfg
  export PATH=$here/mock:$ORIG_PATH AFT_NOTIFY=0 AFT_SETTLE=0.2
  unset AFT_VOLUME AFT_MEDIA AFT_LOOP AFT_NO_MOVE AFT_MONITOR MOCK_FFMPEG_SECONDS MOCK_FFMPEG_FAIL MOCK_FAIL_LOAD MOCK_FFMPEG_STDIN
  printf '1\talsa_input.usb-mic\t-\n2\talsa_output.speakers.monitor\t-\n251\tbluez_input.dualsense\t-\n' >"$MOCK_PA/sources.tsv"
  printf '3\talsa_output.speakers\t-\n' >"$MOCK_PA/sinks.tsv"
  printf '10\t1\tchromium\n11\t251\tdiscord\n' >"$MOCK_PA/outputs.tsv"
  : >"$MOCK_PA/modules.tsv"
  echo alsa_input.usb-mic >"$MOCK_PA/default_source"
  echo 1000 >"$MOCK_PA/next"
  media=$t/clip.m4a
  : >"$media"
}

# helpers ---------------------------------------------------------------
out_src() { # name of the source capture stream $1 is attached to
  local s; s=$(awk -F'\t' -v i="$1" '$1 == i {print $2}' "$MOCK_PA/outputs.tsv")
  awk -F'\t' -v s="$s" '$1 == s {print $2}' "$MOCK_PA/sources.tsv"
}
default_src() { cat "$MOCK_PA/default_source"; }
nmods() { wc -l <"$MOCK_PA/modules.tsv" | tr -d ' '; }
statedir() { echo "$XDG_RUNTIME_DIR/aft"; }
player_pid() { read -r p _ <"$(statedir)/player.pid"; echo "$p"; }
super_pid() { read -r p _ <"$(statedir)/supervisor.pid"; echo "$p"; }
wait_gone() { local i; for ((i = 0; i < 60; i++)); do [[ -e $1 ]] || return 0; sleep 0.1; done; return 1; }

check() { # check <description> <command...>
  if "${@:2}"; then return 0; fi
  echo "    FAIL [$current]: $1" >&2
  failed=1
}
eq() { [[ $1 == "$2" ]] || { echo "    expected '$2', got '$1'" >&2; return 1; }; }
run_rc() { "$@" >/dev/null 2>&1; echo $?; }

run_test() {
  current=$1 failed=0
  setup "$1"
  "$1"
  "$aft" stop >/dev/null 2>&1 || true
  if ((failed)); then echo "not ok - $1"; else echo "ok - $1"; fi
}

# tests -----------------------------------------------------------------
test_round_trip() {
  check "start succeeds" eq "$(run_rc "$aft" start "$media")" 0
  check "default is aft_mic" eq "$(default_src)" aft_mic
  check "chromium moved" eq "$(out_src 10)" aft_mic
  check "discord moved" eq "$(out_src 11)" aft_mic
  check "two modules" eq "$(nmods)" 2
  check "status active" eq "$(run_rc "$aft" status)" 0
  check "ffmpeg targets aft_sink" grep -q -- '-device aft_sink' "$MOCK_PA/ffmpeg.log"
  check "stop succeeds" eq "$(run_rc "$aft" stop)" 0
  check "default restored" eq "$(default_src)" alsa_input.usb-mic
  check "chromium restored" eq "$(out_src 10)" alsa_input.usb-mic
  check "discord restored" eq "$(out_src 11)" bluez_input.dualsense
  check "modules unloaded" eq "$(nmods)" 0
  check "state removed" test ! -e "$(statedir)"
  check "status inactive" eq "$(run_rc "$aft" status)" 3
  check "second stop reports inactive" eq "$(run_rc "$aft" stop)" 3
}

test_stale_state_repair() {
  "$aft" start "$media" >/dev/null 2>&1
  kill "$(super_pid)" "$(player_pid)"; sleep 0.2  # crash: player gone, state lingers
  check "status reports stale" eq "$("$aft" status 2>/dev/null | awk '/^state/ {print $2}')" stale
  check "toggle starts (not restores)" eq "$(run_rc "$aft" toggle "$media")" 0
  check "now active" eq "$(run_rc "$aft" status)" 0
  check "exactly two modules after repair" eq "$(nmods)" 2
  check "streams on aft_mic" eq "$(out_src 10)" aft_mic
  "$aft" stop >/dev/null 2>&1
  check "original default after repaired session" eq "$(default_src)" alsa_input.usb-mic
  check "original stream source after repaired session" eq "$(out_src 10)" alsa_input.usb-mic
}

test_stale_modules_without_state() {
  "$aft" start "$media" >/dev/null 2>&1
  kill "$(super_pid)" "$(player_pid)"; sleep 0.2
  rm -rf "$(statedir)"  # state lost, modules orphaned
  check "status stale" eq "$("$aft" status 2>/dev/null | awk '/^state/ {print $2}')" stale
  check "stop repairs" eq "$(run_rc "$aft" stop)" 0
  check "orphan modules unloaded" eq "$(nmods)" 0
  check "default not left on removed aft_mic" eq "$(default_src)" alsa_input.usb-mic
}

test_foreign_modules_untouched() {
  printf '7\tmodule-null-sink\tsink_name=aft_sink_other\n8\tmodule-remap-source\tsource_name=other_mic master=x\n' >>"$MOCK_PA/modules.tsv"
  "$aft" start "$media" >/dev/null 2>&1
  "$aft" stop >/dev/null 2>&1
  check "foreign modules kept" eq "$(cut -f1 "$MOCK_PA/modules.tsv" | tr '\n' ' ')" "7 8 "
}

test_restore_by_name_after_index_change() {
  "$aft" start "$media" >/dev/null 2>&1
  # PipeWire re-creates the DualSense node: same name, new index (251 -> 1141).
  sed -i 's/^251\t/1141\t/' "$MOCK_PA/sources.tsv"
  "$aft" stop >/dev/null 2>&1
  check "discord back on dualsense by name" eq "$(out_src 11)" bluez_input.dualsense
  check "chromium back on usb mic" eq "$(out_src 10)" alsa_input.usb-mic
}

test_missing_original_source_fallback() {
  "$aft" start "$media" >/dev/null 2>&1
  sed -i '/alsa_input.usb-mic/d' "$MOCK_PA/sources.tsv"  # unplugged during the session
  "$aft" stop >/dev/null 2>&1
  check "default falls back to a real source" eq "$(default_src)" bluez_input.dualsense
  check "chromium moved to fallback" eq "$(out_src 10)" bluez_input.dualsense
  check "modules unloaded" eq "$(nmods)" 0
}

test_user_changed_default_respected() {
  "$aft" start "$media" >/dev/null 2>&1
  echo bluez_input.dualsense >"$MOCK_PA/default_source"
  "$aft" stop >/dev/null 2>&1
  check "user's new default kept" eq "$(default_src)" bluez_input.dualsense
}

test_double_toggle() {
  check "toggle on" eq "$(run_rc "$aft" toggle "$media")" 0
  check "active" eq "$(run_rc "$aft" status)" 0
  check "toggle off" eq "$(run_rc "$aft" toggle "$media")" 0
  check "inactive" eq "$(run_rc "$aft" status)" 3
  check "restored" eq "$(default_src)" alsa_input.usb-mic
  # Key repeat: a second invocation while the lock is held is dropped with 75.
  flock "$XDG_RUNTIME_DIR/aft.lock" sleep 1 &
  sleep 0.2
  check "busy while locked" eq "$(run_rc "$aft" toggle "$media")" 75
  wait
  # Concurrent presses: one wins, the other is dropped; never half-toggled.
  "$aft" toggle "$media" >/dev/null 2>&1 & "$aft" toggle "$media" >/dev/null 2>&1 & wait
  local st; st=$(run_rc "$aft" status)
  if [[ $st == 0 ]]; then check "consistent active" eq "$(nmods)" 2; else check "consistent inactive" eq "$(nmods)" 0; fi
}

test_natural_end_auto_restore() {
  export MOCK_FFMPEG_SECONDS=0.6
  "$aft" start "$media" >/dev/null 2>&1
  check "active while playing" eq "$(default_src)" aft_mic
  check "state removed after media ends" wait_gone "$(statedir)"
  sleep 0.2
  check "default restored" eq "$(default_src)" alsa_input.usb-mic
  check "streams restored" eq "$(out_src 11)" bluez_input.dualsense
  check "modules unloaded" eq "$(nmods)" 0
}

test_player_failure_rolls_back() {
  export MOCK_FFMPEG_FAIL=1
  check "exit 4" eq "$(run_rc "$aft" start "$media")" 4
  check "no modules" eq "$(nmods)" 0
  check "default untouched" eq "$(default_src)" alsa_input.usb-mic
  check "no state" test ! -e "$(statedir)"
}

test_module_failure_rolls_back() {
  export MOCK_FAIL_LOAD=remap
  check "start fails" eq "$(run_rc "$aft" start "$media")" 1
  check "null sink unloaded" eq "$(nmods)" 0
  check "no state" test ! -e "$(statedir)"
}

test_no_move() {
  "$aft" start --no-move "$media" >/dev/null 2>&1
  check "default switched" eq "$(default_src)" aft_mic
  check "stream not moved" eq "$(out_src 10)" alsa_input.usb-mic
}

test_missing_media() {
  check "exit 6" eq "$(run_rc "$aft" start "$scratch/nope.mp4")" 6
  check "nothing loaded" eq "$(nmods)" 0
}

test_config_parsed_not_sourced() {
  cat >"$XDG_CONFIG_HOME/aft/config" <<EOF
# comment
AFT_MEDIA="$media"
\$(touch $scratch/pwned)
EVIL=\$(touch $scratch/pwned)
EOF
  check "toggle uses AFT_MEDIA" eq "$(run_rc "$aft" toggle)" 0
  check "config not executed" test ! -e "$scratch/pwned"
  "$aft" stop >/dev/null 2>&1
  check "env overrides config" eq "$(AFT_MEDIA=/nonexistent run_rc "$aft" start)" 6
}

test_status_json() {
  "$aft" start "$media" >/dev/null 2>&1
  local j; j=$("$aft" status --json)
  check "json state active" grep -q '"state":"active"' <<<"$j"
  if command -v jq >/dev/null; then check "valid json" jq -e . <<<"$j" >/dev/null; fi
}

test_stdin_and_url_inputs() {
  check "stdin accepted" eq "$(echo x | AFT_YTDLP=never "$aft" start - >/dev/null 2>&1; echo $?)" 0
  check "ffmpeg reads pipe:0" grep -q -- '-i pipe:0' "$MOCK_PA/ffmpeg.log"
  "$aft" stop >/dev/null 2>&1
  check "url passed through" eq "$(AFT_YTDLP=never run_rc "$aft" start https://example.invalid/a.mp3)" 0
  check "ffmpeg got url" grep -q -- '-i https://example.invalid/a.mp3' "$MOCK_PA/ffmpeg.log"
}

test_stdin_reaches_player() {
  export MOCK_FFMPEG_STDIN=1
  echo payload | "$aft" start - >/dev/null 2>&1
  check "player read the pipe" eq "$(cat "$MOCK_PA/stdin")" payload
}

test_local_file_with_colon() {
  local odd="$scratch/$current/talk: part 1.m4a"; : >"$odd"
  check "starts" eq "$(run_rc "$aft" start "$odd")" 0
  check "explicit file protocol" grep -qF -- "-i file:$odd" "$MOCK_PA/ffmpeg.log"
}

test_mic_description_quoting() {
  # PulseAudio only accepts a value containing spaces when the whole value is quoted.
  "$aft" start "$media" >/dev/null 2>&1
  check "whole value quoted" grep -qF "source_properties='device.description=\"AFT Microphone\"'" "$MOCK_PA/modules.tsv"
}

test_restores_when_player_is_killed() {
  "$aft" start "$media" >/dev/null 2>&1
  kill -KILL "$(player_pid)"
  check "supervisor restored" wait_gone "$(statedir)"
  check "default restored" eq "$(default_src)" alsa_input.usb-mic
}

test_extract() {
  cd "$scratch/$current" || return
  mkdir a.b
  check "extension added, directory kept" eq "$("$aft" extract "$media" a.b/voice 2>/dev/null)" a.b/voice.m4a
  check "stdin" eq "$(echo x | "$aft" extract - 2>/dev/null)" aft-audio.m4a
  check "refuses to overwrite" eq "$(run_rc "$aft" extract "$media" a.b/voice.m4a)" 1
  cd "$here" || return
}

test_pause_resume() {
  check "pause when inactive" eq "$(run_rc "$aft" pause)" 3
  "$aft" start "$media" >/dev/null 2>&1
  check "pause" eq "$(run_rc "$aft" pause)" 0
  check "reported" grep -q '"state":"active","paused":true' <<<"$("$aft" status --json)"
  check "mic kept" eq "$(default_src)" aft_mic
  check "resume" eq "$(run_rc "$aft" resume)" 0
  check "playing" grep -q '"paused":false' <<<"$("$aft" status --json)"
  check "toggle pauses" eq "$("$aft" pause --toggle)" "aft: paused"
  check "toggle resumes" eq "$("$aft" pause --toggle)" "aft: playing"
  "$aft" pause >/dev/null 2>&1
  local pid; pid=$(player_pid)
  check "stop while paused" eq "$(run_rc "$aft" stop)" 0
  check "paused player gone" eq "$(awk '$3 !~ /[ZX]/ {print "alive"}' "/proc/$pid/stat" 2>/dev/null)" ""
  check "restored" eq "$(default_src)" alsa_input.usb-mic
}

test_playback_options() {
  check "start" eq "$(run_rc "$aft" start "$media" --from 1:30 --volume -6dB --speed 1.5 --monitor)" 0
  check "seek and rate" grep -q -- '-ss 1:30 -readrate 1.5 -i' "$MOCK_PA/ffmpeg.log"
  check "filters on both outputs" eq "$(grep -o -- '-af volume=-6dB,atempo=1.5' "$MOCK_PA/ffmpeg.log" | wc -l | tr -d ' ')" 2
  "$aft" stop >/dev/null 2>&1
  local bad
  for bad in "--from x" "--volume loud" "--speed 9" "--speed" "--from 5 --loop"; do
    # shellcheck disable=SC2086 # split into words on purpose
    check "rejects $bad" eq "$(run_rc "$aft" start "$media" $bad)" 2
  done
  check "volume cannot inject a filter" eq "$(AFT_VOLUME='1,anull' run_rc "$aft" start "$media")" 2
}

test_doctor() {
  check "healthy" eq "$(run_rc "$aft" doctor)" 0
  "$aft" start "$media" >/dev/null 2>&1
  kill -KILL "$(super_pid)" "$(player_pid)"; sleep 0.2
  check "stale" eq "$(run_rc "$aft" doctor)" 1
}

test_cli_basics() {
  check "start -- without media" eq "$(run_rc "$aft" start --)" 2
  check "two media" eq "$(run_rc "$aft" start "$media" -- "$media")" 2
  check "status bad option" eq "$(run_rc "$aft" status --jsno)" 2
  check "--help" eq "$(run_rc "$aft" --help)" 0
  check "--version" grep -q '^aft ' <<<"$("$aft" --version)"
  check "unknown command" eq "$(run_rc "$aft" bogus)" 2
  check "devices lists real sources" grep -q 'alsa_input.usb-mic' <<<"$("$aft" devices)"
}

ORIG_PATH=$PATH
# Each test has its own scratch directory, so they run in parallel, one subshell each.
mkdir "$scratch/results"
mapfile -t tests < <(declare -F | awk '$3 ~ /^test_/ {print $3}' | grep -F -- "${1:-}")
for t in "${tests[@]}"; do
  while (($(jobs -rp | wc -l) >= ${JOBS:-4})); do wait -n; done
  (trap - EXIT; run_test "$t") >"$scratch/results/$t" 2>&1 &
done
wait
for t in "${tests[@]}"; do cat "$scratch/results/$t"; done
fail=$(cat "$scratch"/results/* | grep -c '^not ok')
echo "# $((${#tests[@]} - fail)) passed, $fail failed"
((${#tests[@]} > 0 && fail == 0))
