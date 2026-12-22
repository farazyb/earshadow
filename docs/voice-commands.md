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
- A spoken stop also closes the app, because audio_service keeps its
  foreground service while the activity is alive.
- The home-screen shortcut "Start session" starts a session, or resumes a
  paused one.

## Keywords

`assets/voice/keywords.txt` is made by `tool/make_voice_keywords.py` (threshold
0.1, boost 4.0). Recorded phrases from two Windows voices at three speaking
rates, with the sample offset varied, were detected 108 of 108 times offline at
these values (87 percent of phrases captured back from the emulator's
microphone, against 72 percent at boost 2 and threshold 0.25), with no false hit in sentences that hold the command words
without the wake word. The one text that does hit is one where "coach" is
directly followed by "Resume". Detection on the emulator is lower than
offline; see the task report.

## Emulator proof

`tool/voice_session.sh <speech-dir> <evidence-dir>` plays recorded speech into
the emulator's microphone (`tool/inject_speech.py`, emulator started with
`-grpc 8554`) and checks every command, the shortcut and the spoken stop.
Injection gain is 0.4 because the emulator amplifies injected audio into
clipping.
