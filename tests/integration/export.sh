#!/usr/bin/env bash
# The view export (docs/configuration.md, remembered state and view
# export) in the real window against the fixture daemon: state.json names
# the station on screen with the frame's scan time and whether that frame
# is the live head. The archive fixture is not a live source, so the frame
# on screen is archived and `live` is false; the bar takes a new sweep the
# way a live volume arrives, and that sweep is the live head.
#
# The window and the bar are separate processes on one state.json: the
# window owns the camera, the bar only the on-screen view. The check pans
# the window for real and then lets the bar write, so the bar's own view
# of the file must not come back over the pan.
set -euo pipefail
# shellcheck source=tests/integration/common.sh
source "$(dirname "$0")/common.sh"
cd "$(dirname "$0")/../.."
check_dir="$PWD/target/check-export"
rm -rf "$check_dir"
mkdir -p "$check_dir"
stage_ui "$check_dir/ui"
cp tests/harnesses/location.qml "$check_dir/ui/shell.qml"
stage_ui "$check_dir/bar"
cp tests/harnesses/export-bar.qml "$check_dir/bar/shell.qml"
# Oklahoma City: the nearest radar is KTLX, the station the archive
# fixture holds, so the window's frame is the archived scan.
printf '{\n  "name": "Oklahoma City",\n  "latitude": 35.4676,\n  "longitude": -97.5164\n}\n' > "$check_dir/weather.json"
: > "$check_dir/config.toml"
export OMASTORM_CONFIG="$check_dir/config.toml"
export OMASTORM_LOCATION="$check_dir/weather.json"
export OMASTORM_STATE="$check_dir/state.json"
export OMASTORM_SWEEP_TRIGGER="$check_dir/sweep"
export OMASTORM_SWEEP_SCAN="2013-05-20T20:22:00Z"
bar_pid=
pid=
cleanup() {
  if [[ -n $bar_pid ]]; then
    kill "$bar_pid" 2>/dev/null || true
    wait "$bar_pid" 2>/dev/null || true
  fi
  if [[ -n $pid ]]; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
  return 0
}
trap cleanup EXIT
# Both logs: the window's and the bar's.
fail() {
  printf '%s\n' "$@" >&2
  for log in "$check_dir/log" "$check_dir/bar-log"; do
    [[ -f $log ]] && cat "$log" >&2
  done
  exit 1
}
call() { quickshell ipc --pid "$pid" call keys "$@"; }
field() { call field "$1"; }
bar_call() { quickshell ipc --pid "$bar_pid" call locationTest "$@"; }
# `//` would swallow a JSON false, which is one of the values here.
exported() { jq -r --arg k "$1" 'if has($k) then (.[$k] | tostring) else empty end' "$OMASTORM_STATE" 2>/dev/null; }
until_exported() { # key, wanted
  for _ in {1..100}; do [[ $(exported "$1") == "$2" ]] && return; sleep .1; done
  return 1
}

# The bar starts first: it holds the camera it launched with, the way the
# bar process does when the user has already panned the window.
OMASTORM_QML="$check_dir/bar/shell.qml" bash run.sh > "$check_dir/bar-log" 2>&1 &
bar_pid=$!
for _ in {1..100}; do [[ $(bar_call ready) == true ]] && break; sleep .1; done
[[ $(bar_call ready) == true ]] || fail "The bar never became ready"

OMASTORM_QML="$check_dir/ui/shell.qml" bash run.sh > "$check_dir/log" 2>&1 &
pid=$!
wait_window_ready "$pid" || fail "The window never became ready for navigation"

# The export names the station on screen, the frame's scan time, and
# whether that frame is the live head. The fixture frame is archived, so
# it is not the live head.
until_exported site KTLX || fail "The export never named the station on screen: $(cat "$OMASTORM_STATE" 2>/dev/null || echo '(no file)')"
scan=$(exported scan)
[[ $scan =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || fail "The exported scan is not an RFC 3339 instant: $scan"
[[ $(exported live) == false ]] || fail "An archived scan was exported as the live head: $(cat "$OMASTORM_STATE")"

# A real pan in the window: the camera on disk is the user's.
before_lon=$(field lon)
call run pan_left
want_lat=$(field lat); want_lon=$(field lon); want_span=$(field span)
[[ $want_lon != "$before_lon" ]] || fail "The pan did not move the camera"
wait_saved_view "$OMASTORM_STATE" "$want_lat" "$want_lon" "$want_span" \
  || fail "The pan did not reach state.json: $(cat "$OMASTORM_STATE" 2>/dev/null || echo '(no file)')"

# The bar takes a new sweep: the on-screen view changes and the bar writes
# it over what is on disk. The camera is the window's and must survive.
: > "$OMASTORM_SWEEP_TRIGGER"
until_exported scan "$OMASTORM_SWEEP_SCAN" || fail "The bar's sweep never reached state.json: $(cat "$OMASTORM_STATE")"
[[ $(exported live) == true ]] || fail "The bar's live sweep was not exported as the live head: $(cat "$OMASTORM_STATE")"
[[ $(exported site) == KTLX ]] || fail "The bar's sweep named another station: $(cat "$OMASTORM_STATE")"
wait_saved_view "$OMASTORM_STATE" "$want_lat" "$want_lon" "$want_span" \
  || fail "The bar's sweep wrote its own camera over the window's pan: $(cat "$OMASTORM_STATE")"

check_qml_log "$check_dir/log"
check_qml_log "$check_dir/bar-log"
echo "EXPORT_PASSED"
