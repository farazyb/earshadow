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
  "title": "Gettysburg Address, sample",
  "language": "en",
  "license": "Public domain: text by Abraham Lincoln, 1863; audio synthesized for this project",
  "sentences": [
    {
      "id": "s001",
      "text": "Four score and seven years ago ...",
      "audio": "clips/001.wav",
      "durationMs": 6564,
      "words": [
        { "text": "Four", "startMs": 164, "endMs": 640 }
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
| `audio` | Clip path relative to the pack folder. It may not start with `/` or contain `..`. Any format `just_audio` plays on Android; the sample uses 16-bit mono WAV. |
| `durationMs` | Clip length in milliseconds. |
| `words` | Spoken words in order. `startMs` and `endMs` are positions in the clip; each word starts at or after the previous one ends and ends inside `durationMs`. |

Word timings are not used by playback yet; later parts (scoring, word lookup) read them.

## Sample pack

`assets/packs/gettysburg` holds seven sentences of the Gettysburg Address (public domain). The audio is made by the Windows speech synthesizer with `tool/make_sample_pack.ps1`; its word timings are the synthesizer's word-boundary positions, scaled to fit the clip, so treat them as approximate.
