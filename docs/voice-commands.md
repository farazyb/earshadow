# Voice commands

While a session plays, the phone listens for the wake word **Coach** followed
by one command: repeat, next, back, skip, pause, resume, stop, where am I, how
am I doing. A command word without the wake word does nothing, so sentence
words such as "next" do not trigger anything while the learner shadows.

## What the learner hears

A command said aloud is answered with a short rising tone and then words:
"Next. Sentence 3.", "Back. Sentence 2.", "Skipped. Sentence 4.", "Again.",
"Going on." or "Paused." Where am I, how am I doing and stop keep their words,
behind the same tone. Next on a sentence not passed still refuses once. Earbud
presses are answered as before, without the tone.

Speech that was noticed and not acted on gets a low tone and "Say that again."
The loop then waits four seconds, and in the four seconds after the app has
finished asking, a command counts without "Coach". The second miss in a row
says instead: "Say next, back, repeat, skip, pause, resume or stop after Coach.
The earbud button works too." A paused session stays paused, and while it is
paused any short speech that is not understood is asked for again.

## How it works

Two listeners share the microphone. The keyword spotter hears a command as it
is said. A second, slower speech recogniser writes down the short speech the
spotter did not act on, which catches many more voices and accents.

- `lib/audio/voice_listener.dart` records 16 kHz mono microphone audio and
  feeds it to sherpa-onnx's keyword spotter (zipformer gigaspeech 3.3M, int8,
  bundled in `assets/voice/`). Everything runs on the phone.
- The microphone runs inside the session's foreground service (types
  mediaPlayback and microphone). The service starts as Get ready opens, while
  the app is still on screen, so the phone may be locked during the count;
  Android refuses to start background microphone use with the screen off.
  Cancel ends it. The listener starts with each session, from a Start button or
  the home-screen shortcut, after the service is up.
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

## The second listener

`lib/voice/command_ear.dart` holds the rules; `lib/voice/sound_match.dart`
matches the recogniser's text.

- The recogniser is Moonshine base English (int8, MIT licence) through
  sherpa-onnx, in its own isolate. It reads speech of at most 4 s followed by
  0.5 s of quiet, with 0.3 s kept before and 0.4 s after, at a standard
  loudness. A spotter match the gate turns away is read too, not dropped.
- Its text is matched by how it sounds: it must begin with a k sound, sit
  within 0.34 of a command and at least 0.05 closer to it than to the next.
  "Couch pulse" and "Coach Paul's" are both pause. The wake word alone is a
  miss.
- Text that sounds more like the sentence being practised than like a command
  is the learner's try: no command, and nothing is asked again.
- One stretch of speech gives at most one command, whichever listener finds it.
  The same command begun before the app started answering the first is dropped.
- A command does not act more than 2.5 s after its speech ended, or once
  another command, press or pause came after it; the app asks again.
- On the phone's own speaker, speech that overlaps the app's voice or tones is
  ignored. On earbuds the microphone does not hear them.
- Debug builds, and builds made with `--dart-define=TRIAL=true`, log each
  stretch: length, peak, what the spotter and the recogniser made of it, the
  decision and the time until the answer began. No sound is kept.

### Its model

The model is not in git: one of its files is over GitHub's size limit. Run
`python tool/fetch_voice_model.py` once before building; it downloads about
290 MB from sherpa-onnx's releases, checks every file's SHA-256 and writes them
to `assets/second_listener/`. `--tiny` fetches the smaller, less accurate tiny
model (about 125 MB) for a phone on which the base model takes more than about
0.8 s to answer. A build without the files uses the spotter alone and says so.

### Measured on recordings

`tool/make_replay_set.py` builds a test set from recorded phrases, and
`dart run tool/replay_voice.dart <set-dir>` replays it through the app's own
listener (Linux x64). On 216 commands spoken by synthetic voices with varied
accents, over hiss as loud as a quiet room's, the spotter and the second
listener together gave:

| Condition | Right | Wrong | Asked again | Nothing |
| --- | --- | --- | --- | --- |
| Clear | 188 | 5 | 6 | 17 |
| 0.4 s pause after "Coach" | 189 | 8 | 6 | 13 |
| 1.2 s pause after "Coach" | 111 | 2 | 49 | 54 |
| Very quiet | 162 | 8 | 18 | 28 |
| Loud hiss | 134 | 11 | 34 | 37 |

All 27 commands in American voices were right. 270 sentences said while each
was the one being practised, and the bundled and everyday packs' clips, gave no
command and nothing asked again; the same sentences as unrelated talk were
asked again once. No person's voice is in these recordings, and the phone's
speed and battery use have not been measured.

## With scoring on

Hear yourself records its turns the same way, so what follows about a command said during a take holds there too.

Commands work while an attempt is being recorded: the listener and the attempt
recorder each open the microphone. A command heard during a take throws the
take away unsent. A take of 4 s of speech or less is also read by the second
recogniser before it is sent, and one that holds a command is neither uploaded
nor scored. Command words can still reach the scoring service inside a longer
take, when neither listener makes them out, or in a build without the second
recogniser's model. A take that the service marks as holding none of the
sentence's words gets no score either (`docs/scoring.md`, The gate).

- "Coach, next" on a sentence not passed is held back like a pressed next. The
  phone says "Not mastered yet. To skip, say next again after Coach.", and a
  second next skips.
- "Coach, skip" is deliberate, so it skips at once. The sentence is stored as
  skipped; a pack run comes back to it at the end, Today's session leaves it
  for tomorrow (`docs/review.md`).
- "Coach, how am I doing" says how many sentences are passed and skipped, and
  the last score of this sentence in this session. Without scoring it says how
  many sentences were practised and how often this one played.

While the learner's try is played back (`docs/scoring.md`, Hearing your try), what happens depends on where the sound goes. With earbuds or headphones connected the microphone cannot hear the try, so listening goes on and a said command stops it. Through the loudspeaker, or when the phone cannot say where sound goes, nothing heard counts as a command until the try has ended, and listening then starts afresh, so words in the recording are not joined to what is said next. Earbud presses and the lock-screen buttons work either way. The exception is the 5 seconds after earbuds connect, when a press on them does nothing, since putting one in touches it. Taking out one of two earbuds and putting it back changes nothing Android reports, so that touch still counts. Android reports a Bluetooth speaker the same way as Bluetooth earbuds, so through one a command word spoken in the try could be heard as a command.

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
stop. Each command must
get one rising tone, and the sentences without the wake word must be neither
obeyed nor asked about. It plays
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
