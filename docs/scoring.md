# Scoring and the mastery gate

With scoring on, each practice loop of a sentence becomes: the clip plays, the phone records the learner until they stop speaking (see Setup), an audio model marks the attempt, and the phone speaks the result.

## What is sent where

The recording (16 kHz mono WAV) and the sentence's text go to OpenRouter's `chat/completions` endpoint as an `input_audio` message, with the learner's OpenRouter key as the bearer token. The model, `google/gemini-3.5-flash-lite` by default, answers with three marks from 0 to 100 and the one word it found least clear: vocabulary (the right words, none dropped or added), pronunciation (sounds, stress, intonation) and fluency (pace, pauses, rhythm). The overall score is their average. A request waits at most 30 seconds to connect and again to be answered, then fails. With voice commands, a recording can contain a spoken command
(`docs/voice-commands.md`, With scoring on).

The model judges against the sentence's text, not against the reference audio, and its marks vary between tries. It is rougher than a per-sound scorer; it gates progress and is not a measurement. A recording with no speech in it is never sent: when nothing rose above the speech level, or its peak is under 0.5% of full scale, the phone says it did not hear the learner.

The recording is deleted from the phone as soon as it is read. The key is kept in Keystore-backed secure storage on the phone, outside Android's backups, and goes only to OpenRouter. A key preset at build time with `--dart-define` is readable in the APK, so it is only for the stand-in check. At the default model an attempt costs about 0.02 US cents, so a session of an hour a day comes to about 1 to 2 US dollars a month.

## The gate

A sentence passes at the pass mark, 70 by default and settable from 40 to 95. The gate is soft:

- Pass: the sentence is stored as mastered, the phone says the score and moves to the next sentence not yet mastered. When none is left ahead, it says how many sentences were skipped and goes back to the first of them; when none were skipped, passing ends the session.
- Miss: the phone says the score and the word that was unclear (or the weakest part when the model names no word), and the sentence loops again.
- Next on a sentence not passed refuses once ("Not mastered yet. Press next again to skip."). A second next straight after, with no other command between, skips it and stores it as skipped. A later pass turns skipped into mastered. On the last sentence, a skip goes back to the first skipped sentence, as a pass does, and so does next on a passed last sentence while any are still skipped.
- Back and repeat are never gated. Next on a mastered sentence moves on at once.
- A said "Coach, next" is gated like a press, and "Coach, skip" skips at once and stores the sentence as skipped (`docs/voice-commands.md`).
- An attempt that gets no score is spoken with its cause and what to do, and the loop carries on (When there is no score, below).

Mastery lives in the app's preferences per pack (`mastery.mastered.<pack>` and `mastery.skipped.<pack>`).

## When there is no score

A refusal that every later attempt would meet turns scoring off for the rest of the session: the sentence loops as on Just repeat, next moves freely, and no further recording is sent. The line is spoken before the next play, again if a command cuts it off, and stays on the Session screen. Sentences passed before it stay passed. The next session tries scoring again.

| What OpenRouter answers | The learner hears that | Scoring |
| - | - | - |
| 401, or 403 for the key's permissions | the key was refused; check it at openrouter.ai and enter it in Settings | off |
| 402, or 403 for a spent budget or key limit | credit or the spending limit ran out; add to it, then start again | off |
| 404, or 400 "not a valid model" | the scoring model would not run; the app may need an update | off |
| nothing: no network, a broken or timed-out connection | there is no connection; check the internet | stays on |
| 408, 429, 5xx, or 402 for requests still in flight | OpenRouter is busy; try again | stays on |
| anything else, including one blocked recording or an unreadable reply | the attempt could not be scored; try again | stays on |

The session log records which of these it was and the HTTP status, never the key.

## Setup

In Settings, keep How you practise on Scored, enter the OpenRouter key and set the pass mark if 70 does not suit. Scoring starts with the next session; without a key, or on Just repeat, the sentence loops. An attempt is recorded until the learner has been quiet for one second after speaking, and at most twice the clip's length; a learner who says nothing by the clip's length plus 0.8 seconds is told they were not heard. The level that counts as speech (-35 dBFS) is untuned, since no spoken trial has run on a phone.

A debug build can take the key without anyone typing it: `OPENROUTER_API_KEY=... tool/import_key.sh` (with the phone on USB) leaves it in the app's private folder, and the app moves it into secure storage and deletes the file when the app opens or a session starts. Release builds never look for the file. "Record with the phone microphone", in Settings, records with the phone's own microphone and keeps the earbuds out of call mode; the default uses whichever microphone Android picks, which is the earbuds' when they are connected.

Without signal the sentence stays locked; the learner can skip it. Word matching on the phone is not built.

## Microphone

The session's foreground service declares the microphone type next to media playback, so Android records with the screen off. Android 14 and newer refuse to raise a service of that type without the microphone permission. The app asks for it on every Android version when a session starts and refuses to start without it, scoring on or off.

## Checks

`tool/screen_off_session.sh` with `SCORING=1` runs the screen-off session against `tool/fake_openrouter.py`, a stand-in for OpenRouter, from an APK built with `--dart-define=OPENROUTER_KEY=standin-key --dart-define=OPENROUTER_URL=http://10.0.2.2:8799/api/v1`. An emulator's microphone is silent unless sound is fed into it, so this run checks recording with the screen off but normally sends nothing to the stand-in; `test/openrouter_scorer_test.dart` covers the request.

To hear a refusal, run the stand-in by hand with a status, as in `python tool/fake_openrouter.py 8799 requests.log 40 402`, and feed speech into an attempt with `tool/inject_speech.py`.

`SCORING=1 tool/voice_session.sh` says voice commands while an attempt is being recorded, against the same stand-in (`docs/voice-commands.md`).
