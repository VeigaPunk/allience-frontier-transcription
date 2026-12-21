#!/usr/bin/env bash
# Improvement gate: lint, test, measure every axis, and refuse any regression.
#   tests/gate.sh            compare with the floor (on origin/main when available)
#   tests/gate.sh --update   also record the measured values as the new floor
# Floor file: tests/axes.tsv, "axis<TAB>better<TAB>value", better = lower | higher.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"
floor=tests/axes.tsv
case ${1:-} in "" | --update) ;; *) echo "usage: tests/gate.sh [--update]" >&2; exit 2 ;; esac

tmp=${TMPDIR:-${XDG_CACHE_HOME:-$HOME/.cache}}
mkdir -p "$tmp"
work=$(mktemp -d "$tmp/aft-gate.XXXXXX")
trap 'rm -rf "$work"' EXIT

shellcheck bin/aft install.sh tests/*.sh tests/mock/*
tests/run.sh | tee "$work/tests.log"

# --- measure: deterministic, on the mocked server with two capture streams ---
export MOCK_PA=$work/pa XDG_RUNTIME_DIR=$work/run XDG_CONFIG_HOME=$work/cfg
export PATH=$root/tests/mock:$PATH AFT_NOTIFY=0 AFT_SETTLE=0.1
mkdir -p "$MOCK_PA" "$XDG_RUNTIME_DIR"
printf '1\tmic\t-\n2\tspeakers.monitor\t-\n' >"$MOCK_PA/sources.tsv"
printf '3\tspeakers\t-\n' >"$MOCK_PA/sinks.tsv"
printf '10\t1\tapp-a\n11\t1\tapp-b\n' >"$MOCK_PA/outputs.tsv"
: >"$MOCK_PA/modules.tsv"; echo mic >"$MOCK_PA/default_source"; echo 100 >"$MOCK_PA/next"
: >"$work/clip.wav"

calls() { # audio server calls made by one aft command
  : >"$MOCK_PA/calls.log"
  bin/aft "$@" >/dev/null 2>&1 || true
  wc -l <"$MOCK_PA/calls.log" | tr -d ' '
}
axis() { printf '%s\t%s\t%s\n' "$@" >>"$work/axes.tsv"; }
axis server_calls_status_inactive lower "$(calls status)"
axis server_calls_start lower "$(calls start "$work/clip.wav")"
axis server_calls_status_active lower "$(calls status)"
axis server_calls_stop lower "$(calls stop)"
bin/aft start "$work/clip.wav" >/dev/null 2>&1
axis server_calls_toggle_off lower "$(calls toggle)"
axis server_calls_devices lower "$(calls devices)"
axis server_calls_doctor lower "$(calls doctor)"
: >"$MOCK_PA/down"
leak=0 wrong=0
for cmd in status devices stop "start $work/clip.wav"; do
  # shellcheck disable=SC2086 # split into words on purpose
  err=$(bin/aft $cmd 2>&1 >/dev/null) && code=0 || code=$?
  leak=$((leak + $(grep -vc '^aft: ' <<<"$err" || true)))
  ((code == 7)) || wrong=$((wrong + 1))
done
rm "$MOCK_PA/down"
axis server_down_raw_error_lines lower "$leak"
axis server_down_wrong_exit_codes lower "$wrong"
axis tmp_fallbacks lower "$(cat bin/aft install.sh tests/*.sh | grep -cF "TMPDIR:-/""tmp" || true)"
axis tests higher "$(grep -c '^ok' "$work/tests.log")"
axis commands higher "$(bin/aft --help | grep -c '^  aft [a-z]')"

# --- compare: main's floor wins, so a branch cannot quietly lower the bar ----
base=${GATE_BASE:-origin/main}
git show "$base:$floor" >"$work/floor.tsv" 2>/dev/null || cp "$floor" "$work/floor.tsv" 2>/dev/null || : >"$work/floor.tsv"
rc=0
awk -F'\t' '
  FILENAME == ARGV[1] { better[$1] = $2; old[$1] = $3; next }
  { seen[$1] = 1; verdict = "same"
    if (!($1 in old)) verdict = "new"
    else if ($3 != old[$1]) verdict = (($3 < old[$1]) == (better[$1] == "lower")) ? "BETTER" : "WORSE"
    if (verdict == "WORSE") bad = 1
    printf "%-7s %-30s %s -> %s\n", verdict, $1, ($1 in old) ? old[$1] : "-", $3 }
  END { for (a in old) if (!(a in seen)) { print "WORSE   " a " is no longer measured"; bad = 1 }
        exit bad }' "$work/floor.tsv" "$work/axes.tsv" || rc=1
if ((rc)); then echo "gate: regression, not accepted" >&2; exit 1; fi

if [[ ${1:-} == --update ]]; then
  cp "$work/axes.tsv" "$floor"; echo "gate: floor recorded in $floor"
elif ! cmp -s "$work/axes.tsv" "$floor"; then
  echo "gate: axes changed; run tests/gate.sh --update and commit $floor" >&2; exit 1
fi
echo "gate: ok"
