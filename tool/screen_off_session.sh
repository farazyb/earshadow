#!/usr/bin/env bash
# Screen-off practice session on a running Android emulator or device.
#
#   tool/screen_off_session.sh [minutes] [evidence-dir]
#
# Installs the debug APK, finishes the welcome, starts a 20 minute session from
# Today, turns the screen off, sends earbud presses (1 = repeat, 2 = next, 3 =
# back), lets the session run for the given minutes (default 10), then checks
# that the screen stayed off, the foreground service and media session are
# alive and the session kept looping, and that after the app is killed the next
# session leaves out what was passed or skipped. Exits non-zero on any failed
# check. Ask for less than 20 minutes: the session ends by itself at 20.
#
# SCORING=1: the session scores attempts. The APK must be built with
#   --dart-define=OPENROUTER_KEY=standin-key --dart-define=OPENROUTER_URL=http://10.0.2.2:8799/api/v1
# and the script runs tool/fake_openrouter.py on port 8799 as the scoring
# service, so the loop is gated on scores: next is pressed twice to skip.
#
# After the screen goes off the script also unplugs the emulated battery and
# forces Doze, as on a phone lying idle on battery, and restores both on exit.
set -euo pipefail
export MSYS_NO_PATHCONV=1

MINUTES="${1:-10}"
OUT="${2:-build/screen_off_session}"
PKG=app.shadowing.screenless_shadowing
APK=build/app/outputs/flutter-apk/app-debug.apk
mkdir -p "$OUT"

restore_power() {
  adb shell dumpsys deviceidle unforce >/dev/null 2>&1 || true
  adb shell dumpsys battery reset >/dev/null 2>&1 || true
}
trap restore_power EXIT

fail() { echo "FAIL: $*" | tee -a "$OUT/result.txt"; exit 1; }
pass() { echo "PASS: $*" | tee -a "$OUT/result.txt"; }
session_log() { adb logcat -d -v epoch -s flutter | grep '\[session\]' || true; }
count() { session_log | grep -c "$1" || true; }

: > "$OUT/result.txt"
adb get-state >/dev/null || fail "no device"
adb install -r "$APK" >/dev/null
adb shell pm clear "$PKG" >/dev/null
# The foreground service declares the microphone type, so the app needs the
# microphone permission before any session; a cleared app has none. Granted up
# front, as is the notification permission, so no system dialog sits over the
# app.
adb shell pm grant "$PKG" android.permission.RECORD_AUDIO
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS
SCORING="${SCORING:-0}"
if [ "$SCORING" = 1 ]; then
  : > "$OUT/openrouter-requests.log"
  python "$(dirname "$0")/fake_openrouter.py" 8799 "$OUT/openrouter-requests.log" &
  FAKE_PID=$!
  trap 'kill $FAKE_PID 2>/dev/null || true; restore_power' EXIT
fi
adb shell input keyevent KEYCODE_WAKEUP
adb logcat -c

adb shell am start -n "$PKG/.MainActivity" >/dev/null

# The screen's accessibility tree, one node per line.
ui_nodes() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
  adb shell cat /sdcard/ui.xml 2>/dev/null | tr '>' '\n' || true
}

# Find the button by its spoken label, as TalkBack would, and tap it. The
# Start button stays disabled until the pack list has loaded, so only an
# enabled one counts. With a second argument "contains" the label need only
# appear inside the spoken description.
tap_label() {
  local label="$1" mode="${2:-exact}" pattern b n
  if [ "$mode" = contains ]; then pattern="content-desc=\"[^\"]*$label"; else pattern="content-desc=\"$label\""; fi
  for _ in $(seq 1 40); do
    b="$(ui_nodes | grep "$pattern" | grep 'enabled="true"' | grep -o 'bounds="[^"]*"' | head -1 || true)"
    if [ -n "$b" ]; then
      n="$(echo "$b" | grep -o '[0-9]\+')"
      set -- $n
      adb shell input tap $((($1 + $3) / 2)) $((($2 + $4) / 2))
      return 0
    fi
    sleep 3
  done
  return 1
}

# Waits until the screen shows text matching the pattern, up to the given seconds.
wait_for_text() {
  local pattern="$1" deadline=$((SECONDS + $2))
  while [ "$SECONDS" -lt "$deadline" ]; do
    ui_nodes | grep -q "$pattern" && return 0
    sleep 3
  done
  return 1
}

# PACK_FROM_SERVER=<title>: download that pack from the processing service
# through Packs, Get more recordings, and practise it instead of the bundled
# sample.
# The service must be running and the APK built with its address and token.
# A cleared app opens on the welcome, whose microphone step is already done.
tap_label "Finish" || fail "welcome never showed an enabled Finish button"
pass "the welcome finished without a key"

START_LABEL="Start practice"
START_LINE='start timed'
if [ -n "${PACK_FROM_SERVER:-}" ]; then
  # A tab's spoken label also says its place in the bar.
  tap_label "Packs" contains || fail "no Packs destination"
  # A tap right after the first frame can land before the app handles input,
  # so open the library again if its screen does not appear.
  for _ in 1 2 3; do
    tap_label "Get more recordings" || fail "no Get more recordings button"
    wait_for_text 'Download finished packs' 15 && break
  done
  tap_label "Download finished packs" || fail "no Download finished packs button"
  wait_for_text 'Downloaded [0-9]* new pack\|already has every pack' 180 \
    || fail "the library screen never reported the download finishing"
  adb shell input keyevent KEYCODE_BACK
  tap_label "$PACK_FROM_SERVER" contains || fail "downloaded pack '$PACK_FROM_SERVER' is not in the list"
  START_LABEL="Practise this pack"
  START_LINE='start pack='
  pass "pack '$PACK_FROM_SERVER' downloaded from the service and opened"
fi

# Long enough that the session is still running when the time asked for is up.
if [ -z "${PACK_FROM_SERVER:-}" ]; then
  tap_label "20 min" contains || fail "no 20 min session length"
fi

# A tap right after the first frame can land before the app handles input,
# so tap again if no session starts within 20 s.
started=0
for attempt in 1 2 3; do
  tap_label "$START_LABEL" || fail "never showed an enabled $START_LABEL button"
  for _ in $(seq 1 10); do
    [ "$(count "$START_LINE")" -ge 1 ] && { started=1; break; }
    sleep 2
  done
  [ "$started" = 1 ] && break
done
[ "$started" = 1 ] || fail "session did not start"
pass "a labelled $START_LABEL button starts a session after Get ready"
pass "session started: $(session_log | grep "$START_LINE" | head -1)"
READY="$(session_log | grep -o 'start timed ready=[0-9]*' | head -1 | sed 's/.*=//' || true)"
adb exec-out screencap -p > "$OUT/session-running.png"

sleep 20
adb shell input keyevent KEYCODE_SLEEP
sleep 3
adb shell dumpsys power | grep -m1 mWakefulness= | tee "$OUT/wakefulness-start.txt"
grep -q 'mWakefulness=Asleep' "$OUT/wakefulness-start.txt" || fail "screen did not turn off"
pass "screen is off"
adb shell dumpsys battery unplug
adb shell dumpsys deviceidle force-idle | tee "$OUT/doze.txt"
[ "$(adb shell dumpsys deviceidle get deep | tr -d '\r')" = IDLE ] || fail "could not force Doze"
pass "battery unplugged and Doze forced"
START_EPOCH="$(date +%s)"

# Earbud buttons with the screen off. The media session service delivers a
# headset-hook key the way a wired or Bluetooth earbud button does; `input
# keyevent` is not used because Android drops its media keys while asleep.
# Several presses in one shell call land about 200 ms apart.
press() {
  local cmds="" i
  for i in $(seq 1 "$1"); do cmds="$cmds cmd media_session dispatch headsethook;"; done
  adb shell "$cmds"
  sleep 6
}
if [ "$SCORING" = 1 ]; then
  # Sentence 1 is never passed (the stand-in marks everything 40), so the
  # first next is refused and only the second skips it. The run ends on
  # sentence 2 so the restart check below can see a saved position.
  press 1; press 2; press 2
else
  press 1; press 2; press 3
  press 2
  adb shell cmd media_session dispatch next; sleep 6
  adb shell cmd media_session dispatch previous; sleep 6
fi

# The presses above must have produced exactly this sequence, in order:
# 1 press repeat, 2 presses next, 3 presses back, 2 presses next, then the
# media keys next and previous.
events() { session_log | grep -oE '\] (repeat|next|back) index=[0-9]+' | sed 's/^] //' | tr '\n' ','; }
EXPECTED='repeat index=0,next index=1,back index=0,next index=1,next index=2,back index=1,'
[ "$SCORING" = 1 ] && EXPECTED='repeat index=0,next index=1,'
ACTUAL="$(events)"
echo "$ACTUAL" > "$OUT/press-sequence.txt"
[ "$ACTUAL" = "$EXPECTED" ] || fail "press sequence was '$ACTUAL', expected '$EXPECTED'"
[ "$(count 'cue spoken')" -ge 1 ] || fail "no spoken cue was logged"
pass "earbud presses and media keys produced the expected ordered sequence while the screen was off"
if [ "$SCORING" = 1 ]; then
  [ "$(count 'next refused index=0')" = 1 ] || fail "the first next on an unpassed sentence was not refused exactly once"
  [ "$(count 'skip index=0')" = 1 ] || fail "the second next did not skip the sentence exactly once"
  pass "next was refused once, then skipped the unpassed sentence"
fi

END_EPOCH=$((START_EPOCH + MINUTES * 60))
while [ "$(date +%s)" -lt "$END_EPOCH" ]; do sleep 15; done

adb shell dumpsys power | grep -m1 mWakefulness= | tee "$OUT/wakefulness-end.txt"
grep -q 'mWakefulness=Asleep' "$OUT/wakefulness-end.txt" || fail "screen woke during the session"
adb shell dumpsys activity services "$PKG" > "$OUT/services.txt"
grep -q 'isForeground=true' "$OUT/services.txt" || fail "foreground service not running at the end"
# Android silences a background microphone unless the foreground service holds
# the microphone type (0x80), so a recording alone proves nothing.
FGS_TYPES="$(grep -o 'types=0x[0-9a-f]*' "$OUT/services.txt" | head -1 | cut -c7-)"
[ -n "$FGS_TYPES" ] && [ $((FGS_TYPES & 0x80)) -ne 0 ] || fail "foreground service lacks the microphone type (types=${FGS_TYPES:-none})"
pass "foreground service holds the microphone type ($FGS_TYPES)"
adb shell dumpsys media_session > "$OUT/media_session.txt"
grep -q "$PKG" "$OUT/media_session.txt" || fail "media session gone at the end"
session_log > "$OUT/session.log"

# The default everyday pack's longest play-and-gap cycle is under 20 s, so a
# loop logged in the last 30 s shows the session was still going at the end.
LAST_LOOP_TS="$(grep 'loop index' "$OUT/session.log" | tail -1 | awk '{print int($1)}')"
[ -n "$LAST_LOOP_TS" ] || fail "no loops logged"
[ $((END_EPOCH - LAST_LOOP_TS)) -le 30 ] || fail "session stopped looping before the end"
# The learner's gap after a play is never shorter than the clip, so
# consecutive loops of one sentence sit at least two clip lengths apart.
session_log | grep 'loop index=' | awk '
  { ts = $1; for (i = 1; i <= NF; i++) { if ($i ~ /^index=/) idx = substr($i, 7); if ($i ~ /^loops=/) n = substr($i, 7); if ($i ~ /^ms=/) ms = substr($i, 4) }
    if (idx == pidx && n == pn + 1 && ts - pts < 2 * ms / 1000.0) { bad++; print "too close: " $0 }
    pidx = idx; pn = n; pts = ts }
  END { exit bad > 0 }' > "$OUT/loop-gaps.txt" || fail "loops came closer than two clip lengths: $(head -1 "$OUT/loop-gaps.txt")"
pass "loops on one sentence stay at least two clip lengths apart"
if [ "$SCORING" = 1 ]; then
  [ "$(count 'attempt recorded')" -ge 3 ] || fail "fewer than 3 attempts were recorded with the screen off"
  grep -q 'bytes=0' "$OUT/session.log" && fail "an attempt recorded no audio"
  [ "$(count 'recorder unavailable')" = 0 ] || fail "the microphone was refused while the screen was off"
  pass "$(count 'attempt recorded') attempts were recorded with the screen off ($(count 'scored index') scored, $(count 'attempt not heard') silent, $(count 'score failed') failed)"
  pass "stand-in scoring service received $(wc -l < "$OUT/openrouter-requests.log") requests"
fi
pass "after $MINUTES minutes the screen was still off, the service was foreground, the media session active and loops kept coming ($(count 'loop index') loops)"
adb logcat -d -v epoch -s flutter > "$OUT/logcat-flutter.txt"

# Progress is saved on the phone: kill the app and start again. A pack run
# resumes at its saved sentence; Today leaves out what was passed or skipped.
if [ -n "${PACK_FROM_SERVER:-}" ]; then
  SAVED="$(grep -E '\] (next|back) index=' "$OUT/session.log" | tail -1 | sed 's/.*index=//')"
  EXPECTED_LINE="start pack=.*index=$SAVED resumed=true"
else
  GONE="$(grep -E '\] (pass|skip) index=' "$OUT/session.log" | grep -o 'id=[^ ]*' | sort -u | wc -l)"
  [ "$GONE" -ge 1 ] || fail "nothing was passed or skipped, so a restart would prove nothing"
  EXPECTED_LINE="start timed ready=$((READY - GONE)) "
fi
restore_power
adb shell input keyevent KEYCODE_WAKEUP
adb shell am force-stop "$PKG"
adb logcat -c
adb shell am start -n "$PKG/.MainActivity" >/dev/null
if [ -n "${PACK_FROM_SERVER:-}" ]; then
  tap_label "Packs" contains || fail "no Packs destination after restart"
  tap_label "$PACK_FROM_SERVER" contains || fail "pack '$PACK_FROM_SERVER' is gone after restart"
fi
resumed=0
for attempt in 1 2 3; do
  tap_label "$START_LABEL" || fail "no $START_LABEL button after restart"
  for _ in $(seq 1 10); do
    session_log | grep -q "$EXPECTED_LINE" && { resumed=1; break; }
    sleep 2
  done
  [ "$resumed" = 1 ] && break
done
[ "$resumed" = 1 ] || fail "after restart expected '$EXPECTED_LINE', got: $(session_log | grep 'start ' | head -1)"
pass "after the app was killed, the next session remembered the progress: $(session_log | grep "$EXPECTED_LINE" | head -1 | sed 's/.*\[session\] //')"
adb shell am force-stop "$PKG"
