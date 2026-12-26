# Sentence-pack format

Format id: `screenless-shadowing-pack/1`.

A pack is a folder with a `manifest.json` and the audio clips it names. The app finds packs in two places:

- bundled: `assets/packs/<name>/manifest.json`
- on the phone: `<app files folder>/packs/<name>/manifest.json`, which is `/sdcard/Android/data/app.shadowing.screenless_shadowing/files/packs/<name>/` and can be filled with `adb push`

A pack whose manifest does not parse is left out of the list.

## manifest.json

```json
{
  "format": "screenless-shadowing-pack/1",
  "id": "gettysburg-sample",
  "title": "Hard: Gettysburg Address",
  "language": "en",
  "license": "Public domain: text by Abraham Lincoln, 1863; reading by Shurtagal for LibriVox, https://archive.org/details/gettysburg_shurtagal_librivox",
  "sentences": [
    {
      "id": "s001",
      "text": "Four score and seven years ago ...",
      "audio": "clips/001.mp3",
      "durationMs": 9830,
      "words": [
        { "text": "Four", "startMs": 150, "endMs": 500 }
      ]
    }
  ]
}
```

| Field | Rule |
| --- | --- |
| `format` | Must equal `screenless-shadowing-pack/1`. |
| `id`, `title`, `language`, `license` | Non-empty strings. `id` keys saved progress, so keep it stable. |
| `sentences` | Non-empty list, played in order. Sentence `id`s are unique. |
| `audio` | Clip path relative to the pack folder. It may not start with `/` or contain `..`. Any format `just_audio` plays on Android; the sample uses 64 kbit/s mono MP3. |
| `durationMs` | Clip length in milliseconds. |
| `words` | Spoken words in order. `startMs` and `endMs` are positions in the clip; each word starts at or after the previous one ends and ends inside `durationMs`. |

Word timings are not used by playback or scoring yet; word lookup is to read them.

## Bundled packs

`assets/packs/everyday`, "Everyday sentences", holds 40 sentences of 2 to 12 words and 1.2 to 3.4 seconds, shortest first in groups, spoken by one computer voice (Kokoro-82M, Apache 2.0). It has no word timings. It is listed first, so it is what a learner who has practised nothing gets.

`assets/packs/gettysburg`, "Hard: Gettysburg Address", is listed last, after packs on the phone, and holds nine sentences of the Gettysburg Address read by a human, from the LibriVox recording by Shurtagal (public domain). Sentences over 12 seconds are left out. `tool/make_sample_pack.py` cuts the recording into clips and takes word timings from faster-whisper, so they are approximate; it needs ffmpeg and the faster-whisper package.
