# A new sentence: meaning and slow play first

## What happens

A sentence is new while it has never been practised. The first time a session reaches one, in today's session or in Practise this pack, it is introduced:

1. "New sentence."
2. Its meaning, in the language chosen for meanings, spoken by the phone's voice for that language.
3. The clip at 75% speed, at the same pitch.
4. A turn to say it, neither recorded nor scored: twice the clip's length plus 2 seconds, and at least 5 seconds.

Then the sentence goes on as any other: the clip at normal speed and the learner's turn, scored when scoring is on. The introduction runs once. A pause, repeat or interruption before its end starts it over; after its end, repeat plays the clip at normal speed.

Play slowly first, in Settings and on by default, turns steps 3 and 4 off. With it off and no meanings chosen there is no introduction.

With scoring on, the second miss in a row on a sentence brings the slow play back, once, before the next normal play. It does so whether or not Play slowly first is on. A silent turn or a failed scoring request is not a miss.

## Meanings

Welcome and Settings choose a language or No meanings, which is the default: nothing is downloaded until a language is chosen.

Sentences are translated from English on the phone by Google's ML Kit translation (`google_mlkit_translation`). Each language is one model of about 30 MB, downloaded once, on Wi-Fi only. The sentence's text is not sent anywhere; the library does send Google usage and device measurements of its own. Its translations are meant for casual, simple text and can be wrong.

A meaning is saved in the app's preferences the first time it is made, one entry per pack and language (`meanings.<language>.<pack>`), with the text it was made from, and goes when the pack is removed. It shows under the sentence on the Session screen, for new and old sentences alike, and is spoken only during an introduction.

- Without the model, the meaning is left out and the session says once that the download needs Wi-Fi. It asks for the download again.
- Without a voice for the language, the meaning is on the screen only and the session says so once. Settings says so too.
- A translation that takes more than 5 seconds is left out.

Cues are in English, so the voice is switched back to English after each meaning.

## Checks

The translator and the phone's voices exist only on a device. On an emulator or phone, check that:

- choosing a language downloads its model on Wi-Fi and Settings then says it is ready;
- a new sentence is heard as cue, meaning in that language's voice, slow clip, gap, normal clip, and the next cue is English again;
- the slow clip keeps its pitch, plays to its end, and the clip after it is at normal speed;
- a language without a voice shows the meaning and says so once;
- ten sentences of the everyday pack translate acceptably, as judged by someone who reads the language (`tool/translate_ten.dart` prints them).
