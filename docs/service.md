# Processing service

`service/` is a Python service that turns recordings into sentence packs (`docs/pack-format.md`) and serves them to the phone. It runs on the owner's own machine and is meant to be reachable only from the owner's devices.

## What it does

1. `ffmpeg` drops any picture and decodes the audio to 16 kHz mono.
2. `faster-whisper` transcribes with word timings (GPU when available, model `small.en` by default). Silero VAD, the voice-activity detector bundled with faster-whisper, finds the stretches of speech.
3. `shadowing_service/segmenter.py` cuts sentence clips of 1.5 to 5 seconds. A clip ends at a sentence end or at a pause of 0.6 seconds or more; a longer stretch is split at its best sentence end, pause or comma; a shorter one joins its neighbour. Cuts sit in the middle of the VAD silence between two words. Packs made before keep the clips they have.
4. `ffmpeg` cuts each clip as 64 kbit/s mono MP3 and the manifest is written and checked against the pack rules before the pack is moved into place.

## Run it

```
cd service
echo SHADOWING_TOKEN=$(python -c "import secrets;print(secrets.token_urlsafe(24))") > .env
echo BIND_ADDRESS=127.0.0.1 >> .env   # or this machine's home-network or Tailscale address
docker compose up -d --build
```

Docker needs the NVIDIA container toolkit (Docker Desktop on Windows has it) for the GPU. The first job downloads the whisper model into the `shadowing-data` volume.

`WHISPER_DEVICE` is `auto` (default: the GPU when one is visible, otherwise the CPU), `cuda` or `cpu`. The GPU runs float16; the CPU runs int8, which is much slower, so a long recording on a machine without a GPU takes a long time.

The service deletes a recording as soon as its job ends, whether it worked or not. FastAPI's `/docs`, `/redoc` and `/openapi.json` are switched off because they sit outside the token check. The phone deletes its cached copy of a shared file when the job ends.

## Who can reach it

- `BIND_ADDRESS` decides which network interface publishes the port. Use `127.0.0.1`, the machine's home-network address or its Tailscale address, never `0.0.0.0`.
- Every request needs `Authorization: Bearer <SHADOWING_TOKEN>`.
- The service refuses a connection whose source address is public. It reads the socket's address, not `X-Forwarded-For`. Behind Docker's port publishing the source is Docker's gateway, so the bind address is the real fence.
- The phone talks plain HTTP, which is fine over Tailscale (encrypted by the link) and over a trusted home network; the token is visible to anyone on that Wi-Fi.

## API

| Request | Answer |
| --- | --- |
| `GET /library` | curated recordings with `packId` once processed |
| `POST /library/{id}/process` | job for a library item |
| `POST /jobs` (multipart `file`, `title`) | job for an uploaded audio or video file |
| `POST /youtube` (JSON `url`) | job for one public YouTube video; the job's `title` becomes the video's title |
| `POST /tools/update-yt-dlp` | installs the newest yt-dlp and answers its `version` |
| `GET /jobs`, `GET /jobs/{id}` | `state` queued, running, done or failed, with `message` and `packId` |
| `GET /packs`, `GET /packs/{id}/manifest.json`, `GET /packs/{id}/clips/{name}` | finished packs |

## YouTube links

`POST /youtube` takes a link from the YouTube app (`youtube.com`, `m.youtube.com`, `music.youtube.com`, `youtu.be`; any other address is refused, so the downloader never reaches another site or a local file). `yt-dlp` fetches the best audio of that one video (never a playlist, at most 3 hours, not a live stream), and the file goes through the same pipeline as an upload. The audio is deleted when the job ends. A failure ends the job with one plain sentence the phone reads aloud, for example "That video is private" or "YouTube has changed and the downloader needs an update".

yt-dlp is not pinned: `requirements.txt` lists it unpinned and a rebuild takes the newest. YouTube changes break it often, so when a fetch fails because of such a change the service installs the newest release into `TOOLS_DIR` (`/data/tools` in the container, on the volume, ahead of the image's copy) and tries once more. `POST /tools/update-yt-dlp` does the same on request. YouTube's robot check ("prove it is not a robot") answers the same video differently from one request to the next, so the service asks up to three times before reporting it. If it keeps refusing, wait and share the link again; yt-dlp's cookie options are the next step and are not set up.

Fetching YouTube audio breaks YouTube's terms. This is for the owner's own phone and is not meant for a release.

## Library

`service/shadowing_service/catalog.json` lists public-domain recordings: LibriVox readings (dedicated to the public domain) and Voice of America Learning English programs (works of the United States government). Add an entry with `id`, `title`, `source`, `license`, an `https` `url` and `minutes`.

## Phone

Share an audio or video file, or a YouTube video from the YouTube app (Share, then this app), to the app, or set the server address and token under Settings, Server, then open Packs, Get more recordings and choose one. The app speaks each step, downloads the finished pack into its packs folder and lists it under Packs. "Read the library aloud" speaks the numbered list; "Download finished packs" fetches packs that finished while the app was closed.

A build can preset the server with `flutter build apk --dart-define=SERVICE_URL=http://<address>:8765 --dart-define=SERVICE_TOKEN=<token>`; the emulator reaches the host at `http://10.0.2.2:8765`.

## Tests

`cd service && python -m pytest`. `tests/fixtures/declaration_timings.json` holds the real word timings and VAD intervals of the 10-minute LibriVox Declaration of Independence reading; the clip-boundary tests run on it.
