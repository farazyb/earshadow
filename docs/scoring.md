# Scoring and the mastery gate

With scoring on, each practice loop of a sentence becomes: the clip plays, the phone records the learner for the clip's length plus the shadow gap, an audio model marks the attempt, and the phone speaks the result.

## What is sent where

The recording (16 kHz mono WAV) and the sentence's text go to OpenRouter's `chat/completions` endpoint as an `input_audio` message, with the learner's OpenRouter key as the bearer token. The model, `google/gemini-2.5-flash` by default, answers with three marks from 0 to 100: vocabulary (the right words, none dropped or added), pronunciation (sounds, stress, intonation) and fluency (pace, pauses, rhythm). The overall score is their average.

The model judges against the sentence's text, not against the reference audio, and its marks vary between tries. It is rougher than a per-sound scorer; it gates progress and is not a measurement. A recording with no speech in it (peak under 0.5% of full scale) is never sent: the phone says it did not hear the learner.

The recording is deleted from the phone as soon as it is read. The key is kept in the app's private preferences and goes only to OpenRouter. At the default model, a session of an hour a day costs about 2 to 4 US dollars a month.

## The gate

A sentence passes at an overall score of 70. The gate is soft:

- Pass: the sentence is stored as mastered, the phone says the score and moves to the next sentence. Passing the last sentence stops the session.
- Miss: the phone says the score and the weakest part, and the sentence loops again.
- Next on a sentence not passed refuses once ("Not mastered yet. Press next again to skip."). A second next straight after, with no other command between, skips it and stores it as skipped. A later pass turns skipped into mastered.
- Back and repeat are never gated. Next on a mastered sentence moves on at once.
- A scoring failure (no network, refused key) is spoken and the loop carries on; the learner can still skip.

Mastery lives in the app's preferences per pack (`mastery.mastered.<pack>` and `mastery.skipped.<pack>`).

## Setup

Open Scoring settings on the setup screen, paste the OpenRouter key and leave the switch on. Scoring starts with the next session. A build can preset the key with `--dart-define=OPENROUTER_KEY=...`.

## Microphone

The session's foreground service declares the microphone type next to media playback, so Android records with the screen off. Android refuses to raise a service of that type without the microphone permission, so the app asks for it when a session starts and refuses to start without it, scoring on or off.

## Checks

`tool/screen_off_session.sh` with `SCORING=1` runs the screen-off session against `tool/fake_openrouter.py`, a stand-in for OpenRouter, from an APK built with `--dart-define=OPENROUTER_KEY=standin-key --dart-define=OPENROUTER_URL=http://10.0.2.2:8799/api/v1`.
