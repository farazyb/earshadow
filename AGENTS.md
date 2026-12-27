# Screenless shadowing

An Android-only Flutter app for language shadowing with the screen off. It is installed straight onto the owner's phone: no store release, no developer account.

## Layout

- `lib/pack/` sentence-pack format (`docs/pack-format.md`), pack discovery and packs made from typed or shared sentences.
- `lib/review/` spaced review and the practice history; see `docs/review.md`.
- `lib/meaning/` what new sentences mean: on-phone translation, saved meanings and the language settings; see `docs/understand-first.md`.
- `lib/engine/` the session engine in plain Dart: loop, repeat/next/back, earbud press counting. It talks to the outside only through the ports in `ports.dart`.
- `lib/audio/` Android adapters: `just_audio` player, `flutter_tts` cues, `shared_preferences` progress, and the `audio_service` handler that owns the foreground service and media session.
- `lib/voice/` the nine voice commands behind the wake word Coach; `lib/audio/voice_listener.dart` records for them, `lib/voice/command_ear.dart` decides what was said from the keyword spotter and a second recogniser; see `docs/voice-commands.md`.
- `assets/voice/` the bundled keyword model and `keywords.txt` (made by `tool/make_voice_keywords.py`).
- `assets/second_listener/` the second recogniser's model, fetched by `python tool/fetch_voice_model.py` and never committed; `assets/tones/` the your-turn and answering tones (`tool/make_tones.py`).
- `lib/service/` the phone's side of the processing service: HTTP client, share-to-app receiver, spoken library list.
- `lib/scoring/` OpenRouter attempt scorer and the scoring settings; the gate itself is in the engine (`docs/scoring.md`).
- `lib/ui/` the screens; `app_shell.dart` picks between Welcome, the bottom bar (Today, Packs, Progress, Settings), Get ready, Session and Result. Keep every control labelled for TalkBack, and make nothing on the Session screen a live region: TalkBack would speak into a recording.
- `service/` the Python processing service (ffmpeg, faster-whisper, VAD segmentation, pack server); see `docs/service.md`.
- `assets/packs/everyday/` the bundled starter pack (40 short sentences, computer voice), listed first.
- `assets/packs/gettysburg/` the bundled public-domain sample pack (human LibriVox reading), listed last as the hard one; rebuild it with `tool/make_sample_pack.py`.
- `tool/screen_off_session.sh` the screen-off session check.
- `tool/make_replay_set.py`, `tool/replay_voice.dart` replay recorded speech through the app's own listener.
- `tool/voice_session.sh`, `tool/inject_speech.py`, `tool/make_voice_speech.ps1` (or `.py` where Windows voices are not to be had), `tool/check_voice_offline.py` the voice proof: recorded speech played into the emulator's microphone, and the same speech replayed offline.

## Toolchain

Run `python tool/fetch_voice_model.py` before building the app. Flutter stable, the Android SDK with platform 37, and a JDK 17 or newer for Gradle (Android Studio's bundled JBR works; set `JAVA_HOME` to it). If `flutter` is not on `PATH`, clone it with `git clone --depth 1 -b stable https://github.com/flutter/flutter.git` into your own temp folder and put its `bin` on `PATH`; nobody has to install it for you. The emulator image is `Medium_Phone_API_37.0`.

## Draft build

`flutter build apk --release --target-platform android-arm64 -P draft=true` builds "Earshadow draft" (id ending `.draft`), which installs beside the normal app. Run `python tool/fetch_voice_model.py` first, or voice commands lose the second listener. `android/app/src/draft/res` holds the draft's copy of the home-screen shortcut; change it with `main`'s.

## Gate

Run all of these before any change is called done:

1. `flutter analyze` with no issues.
2. `flutter test`.
3. `pytest` in `service/` (`cd service && python -m pytest`; needs `pip install -r requirements.txt -r requirements-dev.txt` and ffmpeg on `PATH`).
4. The screen-off session on the Android emulator, with the emulator booted and `flutter build apk --debug` done:
   `tool/screen_off_session.sh 10 <evidence-folder>`
   (Run it a second time with `SCORING=1` when the change touches scoring, recording, the session service or the engine's gate; see `docs/scoring.md`.) It installs the debug APK, finishes the welcome, starts a session from Today, turns the screen off, sends earbud presses, runs for 10 minutes and checks that the screen stayed off, the foreground service and media session stayed alive and the loop kept going. It exits non-zero on any failed check. A change that cannot affect playback, the service, the manifest, or the screens that start a session may run it with 1 minute instead of 10; say so in the report.

## Rules

- Tests state their intent in a header comment: the user's ask or the bug they guard.
- Earbud press counting lives in `MultiPressDetector`; headset buttons arrive as one `MediaButton.media` click each.
- `AudioService.init` runs once per process; sessions swap engines through `SessionHandler.attach`.
