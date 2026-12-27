#!/usr/bin/env bash
# Voice-command session on a running Android emulator, with recorded speech.
#
#   tool/voice_session.sh <speech-dir> [evidence-dir]
#
# <speech-dir> holds 16 kHz mono WAV files named <phrase>__<voice>_<rate>.wav,
# for example coach_next__david_r0.wav, bare_next__david_r0.wav and
# decoy1__zira_r0.wav, in two voices (see docs/voice-commands.md). The emulator must have been
# started with `-grpc 8554` so tool/inject_speech.py can play into its
# microphone, and `flutter build apk --debug` must be done.
#
# The script installs the APK, starts a session through the home-screen
# shortcut's intent, turns the screen off and forces Doze, then:
#   1. checks the foreground service carries the microphone type,
#   2. plays speech that has command words but no wake word and expects no
#      command to be heard and nothing to be asked again,
#   3. plays "Coach <command>" for all nine commands in two voices and expects
#      each to be heard once, to get one rising tone and to act on the session,
#   4. pauses by voice, uses the shortcut to resume, and stops by voice, which
#      takes two stops: the first only pauses.
#
# SCORING=1: the session scores attempts, and step 2 and 3 are replaced by
# speech said while an attempt is being recorded, against the mastery gate. The
# APK and the stand-in scorer are as for tool/screen_off_session.sh.
#
# It exits non-zero on any failed check.
set -euo pipefail
export MSYS_NO_PATHCONV=1

SPEECH="${1:?speech directory}"
OUT="${2:-build/voice_session}"
PKG=app.shadowing.screenless_shadowing
APK=build/app/outputs/flutter-apk/app-debug.apk
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
mkdir -p "$OUT"

SCORING="${SCORING:-0}"
FAKE_PID=
# The two voices in <speech-dir>.
read -r A B <<< "$(ls "$SPEECH"/coach_next__*_r0.wav | sed 's/.*__\(.*\)_r0\.wav/\1/' | sort | tr '\n' ' ')"

restore_power() {
  adb shell dumpsys deviceidle unforce >/dev/null 2>&1 || true
  adb shell dumpsys battery reset >/dev/null 2>&1 || true
}
finish() {
  flog > "$OUT/flutter-log.txt" 2>&1 || true
  [ -z "$FAKE_PID" ] || kill "$FAKE_PID" 2>/dev/null || true
  restore_power
}
trap finish EXIT

fail() { echo "FAIL: $*" | tee -a "$OUT/result.txt"; exit 1; }
pass() { echo "PASS: $*" | tee -a "$OUT/result.txt"; }
flog() { adb logcat -d -v epoch -s flutter | grep -E '\[(session|voice)\]' || true; }
count() { flog | grep -c -E "$1" || true; }

shortcut() {
  adb shell "am start -n $PKG/.MainActivity --es 'some unique action key' start_session" >/dev/null
}

# Plays one phrase ($1) and waits until any command is heard, playing it once
# more if none was. Then waits for the command's effect and checks, after that
# wait, that exactly one command was heard and that it was $2, and that $3 (an
# ERE over the session log) appeared once more than before. Another command, or
# the right one twice, fails at once naming what was heard: a repeat would play
# into the state that command already changed and hide what was misheard.
say() {
  local wav="$1" keyword="$2" effect="$3"
  local heard_before any_before effect_before tones_before
  tones_before="$(count 'tone heard')"
  heard_before="$(count "voice heard $keyword")"
  any_before="$(count 'voice heard')"
  effect_before="$(count "$effect")"
  for attempt in 1 2; do
    python "$HERE/inject_speech.py" "$SPEECH/$wav"
    for _ in $(seq 1 25); do
      [ "$(count 'voice heard')" -gt "$any_before" ] && break
      sleep 1
    done
    [ "$(count 'voice heard')" -gt "$any_before" ] && break
    echo "NOTE: $wav not heard on attempt $attempt" | tee -a "$OUT/result.txt"
  done
  sleep 4
  local heard any
  heard=$(( $(count "voice heard $keyword") - heard_before ))
  any=$(( $(count 'voice heard') - any_before ))
  [ "$any" = 1 ] && [ "$heard" = 1 ] \
    || fail "$wav: expected $keyword once, heard $any command(s): $(flog | grep 'voice heard' | tail -n "$any" | tr '\n' ' ')"
  [ "$(count "$effect")" -gt "$effect_before" ] \
    || fail "$wav: $keyword was heard but '$effect' never appeared in the session log"
  [ "$(count 'tone heard')" = $((tones_before + 1)) ] \
    || fail "$wav: $keyword did not get exactly one rising tone"
  [ "$(count 'tone failed')" = 0 ] || fail "a tone could not be played"
  pass "$wav -> $keyword -> tone, '$effect'"
}

# Waits for the next attempt to start recording, so that what is played next is
# heard while the attempt recorder and the listener both hold the microphone.
next_take() {
  local before
  before="$(count 'attempt recording')"
  for _ in $(seq 1 90); do
    [ "$(count 'attempt recording')" -gt "$before" ] && return 0
    sleep 0.5
  done
  fail "no attempt started recording"
}

# The latest "voice heard $1" landed in a take (the last recorder event before it
# is a start), and that take was never read back.
heard_in_take() {
  flog | awk -v want="voice heard $1" '
    index($0, want) { inside = open; after = 1; read_back = 0; next }
    /attempt recording/ { open = 1; after = 0; next }
    /attempt recorded/ { open = 0; if (after) read_back = 1; next }
    /cue "|interrupted|pause index/ { open = 0 }
    END { exit !(inside && !read_back) }'
}

# say, with the phrase played into a take.
take_say() {
  next_take
  say "$@"
  heard_in_take "$2" || fail "$1: $2 was not heard while a take was recording, or the take was still read"
  pass "$2 was heard while a take was recording, and that take was thrown away unread"
}

# A sentence without the wake word, said into a take on sentence index $1: it
# must reach the scorer with audio and command nothing.
take_scored() {
  local heard requests
  next_take
  heard="$(count 'voice heard')"
  requests="$(wc -l < "$OUT/openrouter-requests.log")"
  python "$HERE/inject_speech.py" "$SPEECH/decoy2__${A}_r0.wav"
  for _ in $(seq 1 40); do
    [ "$(count "scored index=$1 ")" -ge 1 ] && break
    sleep 1
  done
  [ "$(count "scored index=$1 ")" -ge 1 ] || fail "speech said into a take on index $1 was never scored"
  [ "$(wc -l < "$OUT/openrouter-requests.log")" -gt "$requests" ] || fail "the stand-in scorer received nothing"
  [ "$(count 'voice heard')" = "$heard" ] || fail "speech without the wake word was heard as a command"
  pass "a take recorded beside the listener reached the stand-in scorer: $(tail -1 "$OUT/openrouter-requests.log")"
}

: > "$OUT/result.txt"
[ -n "${A:-}" ] && [ -n "${B:-}" ] || fail "no two voices in $SPEECH"
adb get-state >/dev/null || fail "no device"
adb install -r "$APK" >/dev/null
adb shell pm clear "$PKG" >/dev/null
adb shell pm grant "$PKG" android.permission.RECORD_AUDIO
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS
# The shortcut starts Today's session with the saved length; 20 minutes keeps it
# from ending under the run.
adb shell "run-as $PKG sh -c 'mkdir -p shared_prefs && cat > shared_prefs/FlutterSharedPreferences.xml'" <<'XML'
<map><long name="flutter.today.minutes" value="20" /></map>
XML
if [ "$SCORING" = 1 ]; then
  : > "$OUT/openrouter-requests.log"
  python "$HERE/fake_openrouter.py" 8799 "$OUT/openrouter-requests.log" &
  FAKE_PID=$!
fi
adb shell input keyevent KEYCODE_WAKEUP
adb logcat -c

adb shell dumpsys shortcut "$PKG" > "$OUT/shortcuts.txt" 2>&1 || true
grep -q 'start_session' "$OUT/shortcuts.txt" \
  || fail "the system lists no start_session shortcut for the app"
pass "the system lists the start_session shortcut"

shortcut
for _ in $(seq 1 90); do
  [ "$(count 'start timed')" -ge 1 ] && [ "$(count 'voice listening')" -ge 1 ] && break
  sleep 2
done
[ "$(count 'start timed .*minutes=20')" -ge 1 ] || fail "the shortcut did not start a 20 minute session"
[ "$(count 'voice listening')" -ge 1 ] || fail "voice listening never began"
pass "cold start through the shortcut began a session and the microphone listener without any tap"
adb exec-out screencap -p > "$OUT/session-running.png"

sleep 15
adb shell input keyevent KEYCODE_SLEEP
sleep 3
adb shell dumpsys power | grep -m1 mWakefulness= | tee "$OUT/wakefulness-start.txt"
grep -q 'mWakefulness=Asleep' "$OUT/wakefulness-start.txt" || fail "screen did not turn off"
adb shell dumpsys battery unplug
adb shell dumpsys deviceidle force-idle | tee "$OUT/doze.txt"
[ "$(adb shell dumpsys deviceidle get deep | tr -d '\r')" = IDLE ] || fail "could not force Doze"
pass "screen is off, battery unplugged, Doze forced"

adb shell dumpsys activity services "$PKG" > "$OUT/services.txt"
grep -q 'isForeground=true' "$OUT/services.txt" || fail "foreground service not running"
TYPES="$(grep -o 'isForeground=true.* types=0x[0-9a-f]*' "$OUT/services.txt" | head -1 | grep -o '0x[0-9a-f]*$' || true)"
[ -n "$TYPES" ] || fail "no foreground service type in the dump"
# Android's foreground service type bits: mediaPlayback 0x2, microphone 0x80.
[ $(( TYPES & 0x80 )) -ne 0 ] || fail "foreground service type $TYPES lacks the microphone bit (0x80)"
[ $(( TYPES & 0x2 )) -ne 0 ] || fail "foreground service type $TYPES lacks the mediaPlayback bit (0x2)"
pass "the foreground service type $TYPES holds both mediaPlayback and microphone"

if [ "$SCORING" = 1 ]; then
# The mastery gate by voice, each phrase said while a take is recording. The
# stand-in scorer marks everything 40, so no sentence is ever passed.
take_scored 0
take_say "coach_next__${A}_r0.wav" coach_next 'next refused index=0'
take_say "coach_next__${B}_r0.wav" coach_next 'skip index=0'
pass "a spoken next on an unpassed sentence was refused once, and said again it skipped"
take_scored 1
take_say "coach_how_am_i_doing__${A}_r0.wav" coach_how_am_i_doing \
  '0 passed, 1 skipped\. Your last score on this sentence was 40\.'
take_say "coach_skip__${B}_r0.wav" coach_skip 'skip index=1'
# A first try the spotter misses is scored as that sentence's attempt.
take_say "coach_how_am_i_doing__${B}_r0.wav" coach_how_am_i_doing \
  '0 passed, 2 skipped\. (No score yet|Your last score on this sentence was 40)'
adb shell run-as "$PKG" cat shared_prefs/FlutterSharedPreferences.xml > "$OUT/preferences.xml"
grep 'mastery.skipped' "$OUT/preferences.xml" | grep 's001' | grep -q 's002' \
  || fail "the two skipped sentences are not stored as skipped"
pass "a spoken skip moved at once, and both skipped sentences are stored as skipped"
# The progress report is still being spoken, and on a loudspeaker the app
# ignores what overlaps its own voice.
sleep 8
else
# Speech with command words but no wake word must change nothing. The decoy
# sentences are played at all three rates in both voices, twice, because the
# spotter matches the go-back decoy only some of the time: a clean run says
# something only when "voice ignored" lines show how often the utterance gate
# turned a match away.
HEARD_BEFORE="$(count 'voice heard')"
ASKED_BEFORE="$(count 'voice asks again')"
IGNORED_BEFORE="$(count 'voice ignored')"
python "$HERE/inject_speech.py"   "$SPEECH/bare_next__${A}_r0.wav" "$SPEECH/bare_stop__${A}_r0.wav"   "$SPEECH/bare_next__${B}_r0.wav" "$SPEECH/bare_stop__${B}_r0.wav"
for round in 1 2; do
  for voice in "$A" "$B"; do
    for rate in -1 0 2; do
      for decoy in decoy1 decoy2 decoy3; do
        python "$HERE/inject_speech.py" "$SPEECH/${decoy}__${voice}_r${rate}.wav"
      done
    done
  done
done
sleep 3
[ "$(count 'voice heard')" = "$HEARD_BEFORE" ]   || fail "a command was heard in speech without the wake word: $(flog | grep 'voice heard' | tail -3)"
IGNORED=$(( $(count 'voice ignored') - IGNORED_BEFORE ))
echo "decoy matches the utterance gate rejected: $IGNORED (0 means the spotter never matched a decoy)" | tee -a "$OUT/result.txt"
[ "$(count 'voice asks again')" = "$ASKED_BEFORE" ] \
  || fail "the app asked to hear again after speech that was not for it: $(flog | grep -E 'stretch ms=|asks again' | tail -4)"
pass "command words said in sentences, without the wake word, triggered nothing"

say coach_next__${A}_r0.wav coach_next 'next index=1'
say coach_back__${A}_r0.wav coach_back 'back index=0'
say coach_next__${B}_r0.wav coach_next 'next index=1'
say coach_skip__${A}_r0.wav coach_skip 'skip index=1'
say coach_repeat__${B}_r0.wav coach_repeat 'repeat index=2'
say coach_where_am_i__${A}_r0.wav coach_where_am_i 'where index=2'
say coach_how_am_i_doing__${B}_r0.wav coach_how_am_i_doing 'progress index=2'
say coach_back__${B}_r2.wav coach_back 'back index=1'
say coach_repeat__${A}_r-1.wav coach_repeat 'repeat index=1'
say coach_where_am_i__${B}_r0.wav coach_where_am_i 'where index=1'
say coach_how_am_i_doing__${A}_r0.wav coach_how_am_i_doing 'progress index=1'
say coach_pause__${A}_r0.wav coach_pause 'pause index=1'

# The loop must be silent while paused: no new loop line for 25 s.
LOOPS="$(count 'loop index')"
sleep 25
[ "$(count 'loop index')" = "$LOOPS" ] || fail "the session kept looping while paused"
pass "a spoken pause stopped the loop"

say coach_resume__${B}_r0.wav coach_resume 'resume index=1'
sleep 20
[ "$(count 'loop index')" -gt "$LOOPS" ] || fail "no loop after a spoken resume"
pass "a spoken resume restarted the loop on the same sentence"
fi

# Pause again by voice, then resume with the shortcut with the screen on.
say "coach_pause__${B}_r2.wav" coach_pause 'pause index='
adb shell dumpsys deviceidle unforce >/dev/null
adb shell dumpsys battery reset >/dev/null
adb shell input keyevent KEYCODE_WAKEUP
sleep 2
RESUMES="$(count 'resume index=')"
STARTS="$(count 'start timed')"
shortcut
for _ in $(seq 1 30); do
  [ "$(count 'resume index=')" -gt "$RESUMES" ] && break
  sleep 1
done
[ "$(count 'resume index=')" -gt "$RESUMES" ] || fail "the shortcut did not resume the paused session"
[ "$(count 'start timed')" = "$STARTS" ] || fail "the shortcut started a second session instead of resuming"
pass "the shortcut resumed the paused session instead of starting another"
adb exec-out screencap -p > "$OUT/after-shortcut-resume.png"

adb shell input keyevent KEYCODE_SLEEP
sleep 3
adb shell dumpsys power | grep -m1 mWakefulness= | tee "$OUT/wakefulness-end.txt"
grep -q 'mWakefulness=Asleep' "$OUT/wakefulness-end.txt" || fail "screen did not turn off again"

# The first stop only pauses and asks; the session and the microphone live on.
say "coach_stop__${A}_r0.wav" coach_stop 'pause index='
sleep 3
adb shell dumpsys activity services "$PKG" > "$OUT/services-after-first-stop.txt"
grep -q 'isForeground=true' "$OUT/services-after-first-stop.txt"   || fail "the first spoken stop ended the session; it should only pause"
[ "$(count 'voice stopped')" = 0 ] || fail "the first spoken stop turned the microphone off"
pass "the first spoken stop paused the session and left the service and microphone running"
say "coach_stop__${B}_r0.wav" coach_stop 'stop index='
sleep 5
adb shell dumpsys activity services "$PKG" > "$OUT/services-after-stop.txt"
if grep -q 'isForeground=true' "$OUT/services-after-stop.txt"; then
  fail "foreground service still running after a spoken stop"
fi
[ "$(count 'voice stopped')" -ge 1 ] || fail "the microphone listener did not report stopping"
pass "a second spoken stop ended the session, the foreground service and the microphone"

flog > "$OUT/voice-and-session.log"
