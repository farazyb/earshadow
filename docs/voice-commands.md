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
  mediaPlayback and microphone). The listener starts from the setup screen,
  or from the home-screen shortcut, after the service is up; Android refuses
  to start background microphone use with the screen off.
- A new keyword stream replaces the old one after each hit and after a second
  of silence: one long-running stream stopped matching phrases that a fresh
  one catches.
- `lib/audio/utterance_gate.dart` ignores a match that sits deep inside
  continuous speech: a command is said after a pause (300 ms of quiet) and must
  be matched within 1.5 s of the first sound (2.5 s for where am I and how am I
  doing). "The coach told me to go back" matches "coach back" 2.0 s in and is
  turned away; the log says `voice ignored <keyword> inside a sentence`. The
  cost: "Coach back" said straight on from a sentence, without a pause, is
  ignored too. Quiet is judged against the room: a 100 ms window is quiet when
  its peak is under twice the quietest window of the last five seconds, never
  under 0.01, and under 0.03 in the first two seconds before the room's level
  is known.
- If the microphone permission is refused, the session still starts but its
  foreground service cannot hold the microphone type, so it may stop once the
  screen is off; the setup screen says so.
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

## Keywords

`assets/voice/keywords.txt` is made by `tool/make_voice_keywords.py` (threshold
0.1, boost 4.0, 3.0 for back). Recorded phrases from two Windows voices at three speaking
rates, with the sample offset varied, were detected 108 of 108 times offline at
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
`python tool/check_voice_offline.py <dir> [<clips-dir> ...]` replays them through the app's own
model and keyword file, after one second of silence at three volumes, and
prints how many commands match exactly once, every match in speech without a
wake word, and how many of those the gate would turn away, using a port of
the gate's pause rule, room-relative quiet level and limits. Extra folders of
clips without a wake word, such as the bundled pack's mp3 clips
(`assets/packs/gettysburg/clips`, decoded with ffmpeg), count every match in
them as a false trigger. Both tools need nothing from the phone.

## Emulator proof

`tool/voice_session.sh <speech-dir> <evidence-dir>` plays recorded speech into
the emulator's microphone (`tool/inject_speech.py`, emulator started with
`-grpc 8554`; set `EMULATOR_GRPC_PORT` and `ANDROID_SERIAL` for a second
emulator) and checks every command, the shortcut and the spoken stop. It plays
the decoy sentences twice and writes how many matches the gate rejected to
`result.txt`: a clean run with a count of 0 proves only that the spotter missed
the decoy, not that the gate worked; the gate is proven by
`test/utterance_gate_test.dart` and the offline check.
Injection gain is 0.4 because the emulator amplifies injected audio into
clipping.
