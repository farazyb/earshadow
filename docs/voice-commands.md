# Voice commands

While a session plays, the phone listens for the wake word **Coach** followed
by one command: repeat, next, back, skip, pause, resume, stop, where am I, how
am I doing. A command word without the wake word does nothing, so sentence
words such as "next" do not trigger anything while the learner shadows.

## How it works

- `lib/audio/voice_listener.dart` records 16 kHz mono microphone audio and
  feeds it to sherpa-onnx's keyword spotter (zipformer gigaspeech 3.3M, int8,
  bundled in `assets/voice/`). Everything runs on the phone.
- The microphone runs inside the session's foreground service (types
  mediaPlayback and microphone). The listener starts with each session,
  from a Start button or the home-screen shortcut, after the service is up; Android refuses
  to start background microphone use with the screen off.
- A new keyword stream replaces the old one after each hit and after a second
  of silence: one long-running stream stopped matching phrases that a fresh
  one catches.
- `lib/audio/utterance_gate.dart` ignores a match that sits deep inside
  continuous speech: a command is said after a pause (300 ms of quiet) and must
  be matched within 2.0 s of the first sound (1.5 s for back, 2.5 s for where
  am I and how am I doing). "The coach told me to go back" matches "coach back"
  2.0 s in with the Windows voice and is turned away; the log says `voice
  ignored <keyword> inside a sentence`. It does not stop every sentence: some
  synthetic voices had that one matched 1.5 s in or sooner, and one had
  another sentence matched as "coach stop" 1.3 s in, and both act. Back has
  the tighter limit because it is the command sentences were most often heard
  as. The cost: a command said straight on from a sentence, without a pause,
  is ignored too. Quiet is judged against the room: a 100 ms window is quiet
  when its peak is under twice the quietest window of the last five seconds,
  never under 0.01, and under 0.03 in the first two seconds before the room's
  level is known.
- If the microphone permission is refused, no session starts
  (`docs/scoring.md`, Microphone). A listener that cannot start for any other
  reason leaves the session running; the session screen says why and the app
  says it aloud before the next play.
- Stop takes two phrases. The first "Coach, stop" pauses and says "Paused. To
  end, say stop again after Coach." (the wake word is kept away from "stop" so
  the phone's own speaker cannot count as the second stop); a second one while
  still paused ends the session. Playing again, however it starts, or another
  pause in between cancels it. A command heard as stop by
  mistake (one run heard "Coach, back" as stop) therefore costs a pause, not a
  screen-off session.
- The second stop also closes the app, because audio_service keeps its
  foreground service while the activity is alive.
- The home-screen shortcut "Start shadowing" starts a session, or resumes a
  paused one.

## With scoring on

Hear yourself records its turns the same way, so what follows about a command said during a take holds there too.

Commands work while an attempt is being recorded: the listener and the attempt
recorder each open the microphone. A command heard during a take throws the
take away unsent. The command words can still reach the scoring service: when
the spotter misses them or the gate turns them away they are scored as part of
the attempt, and when the take reaches its length limit while they are still
being said it is sent and only its score is dropped.

- "Coach, next" on a sentence not passed is held back like a pressed next. The
  phone says "Not mastered yet. To skip, say next again after Coach.", and a
  second next skips.
- "Coach, skip" is deliberate, so it skips at once. The sentence is stored as
  skipped; a pack run comes back to it at the end, Today's session leaves it
  for tomorrow (`docs/review.md`).
- "Coach, how am I doing" says how many sentences are passed and skipped, and
  the last score of this sentence in this session. Without scoring it says how
  many sentences were practised and how often this one played.

While the learner's try is played back (`docs/scoring.md`, Hearing your try), what happens depends on where the sound goes. With earbuds or headphones connected the microphone cannot hear the try, so listening goes on and a said command stops it. Through the loudspeaker, or when the phone cannot say where sound goes, nothing heard counts as a command until the try has ended, and listening then starts afresh, so words in the recording are not joined to what is said next. Earbud presses and the lock-screen buttons work either way. Android reports a Bluetooth speaker the same way as Bluetooth earbuds, so through one a command word spoken in the try could be heard as a command.

## Keywords

`assets/voice/keywords.txt` is made by `tool/make_voice_keywords.py` (threshold
0.1, boost 4.0, 3.0 for back). Recorded phrases from two Windows voices at three speaking
rates, with the sample offset varied, were detected 108 of 108 times offline by
the spotter alone (there was no utterance gate yet) at
these values (87 percent of phrases captured back from the emulator's
microphone, against 72 percent at boost 2 and threshold 0.25), with no false hit in sentences that hold the command words
without the wake word. The one text that does hit is one where "coach" is
directly followed by "Resume". Detection on the emulator is lower than
offline. Boost and threshold cannot tell the go-back decoy from a command (the
same three decoy matches appear at every boost from 1.0 to 4.0, and a
threshold that removes them loses 11 of 18 real back commands), which is why
the utterance gate exists.

## Recorded speech and the offline check

`tool/make_voice_speech.ps1 <dir>` (Windows) makes the recordings with the
Microsoft David and Zira voices: the nine commands behind "Coach", bare command
words and three decoy sentences, at three speaking rates.
Elsewhere, `python tool/make_voice_speech.py <dir> <voice.onnx> <voice.onnx>`
speaks the same phrases with two Piper voices. They are a stand-in: the
keywords were tuned on the Windows voices. The voice proof on Linux used
`en_US-amy-medium` and `en_US-lessac-medium` at their own pace. Over ten Piper
voices, four placements of each clip against the spotter's frames, the spotter
matched 780 of 1080 commands and the gate turned none of those away; with 1.5 s
for every command it would have turned away 131. Voices differed widely (32 to
97 of 108), and so can two placements of one clip. No person's voice has been
tried.
`python tool/check_voice_offline.py <dir> [<clips-dir> ...]` replays them through the app's own
model and keyword file, after one second of silence at three volumes, and
prints how many commands match exactly once and pass the gate, how many more
match and are turned away, every match in speech without a
wake word, and how many of those the gate would turn away, using a port of
the gate's pause rule, room-relative quiet level and limits. Extra folders of
clips without a wake word, such as the bundled pack's mp3 clips
(`assets/packs/gettysburg/clips`, decoded with ffmpeg), count every match in
them as a false trigger. Both tools need nothing from the phone.

## Emulator proof

`tool/voice_session.sh <speech-dir> <evidence-dir>` plays recorded speech into
the emulator's microphone (`tool/inject_speech.py`, emulator started with
`-grpc 8554 -grpc-use-token`; set `EMULATOR_GRPC_PORT` and `ANDROID_SERIAL` for
another port or emulator) and checks every command, the shortcut and the spoken
stop. It plays
the decoy sentences twice and writes how many matches the gate rejected to
`result.txt`: a clean run with a count of 0 proves only that the spotter missed
the decoy, not that the gate worked; the gate is proven by
`test/utterance_gate_test.dart` and the offline check.
Injection gain is 0.4 because the emulator amplifies injected audio into
clipping.

With `SCORING=1`, and the APK built for the stand-in scorer as in
`docs/scoring.md`, the script instead speaks while an attempt is being
recorded: a sentence without the wake word, which must reach the scorer, then
next twice, how am I doing and skip, which must be heard and throw their takes
away.
