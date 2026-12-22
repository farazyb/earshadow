"""Intent (captain, SCS-3 processing-service): the service "accepts a video or
audio file shared from the phone and items from a curated library ... and serves
packs in the session engine's format that the phone downloads".

Fixture: the clips of the bundled Gettysburg sample pack, a real human reading,
uploaded as the "shared file". Only whisper is replaced: it returns the word
timings the sample pack's manifest already holds for that clip.
"""
import json
import shutil
import subprocess
import time
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from shadowing_service.api import _SAFE, create_app
from shadowing_service.pack import validate_manifest
from shadowing_service.segmenter import Word
from shadowing_service.transcribe import Transcript

REPO = Path(__file__).resolve().parents[2]
SAMPLE = REPO / "assets" / "packs" / "gettysburg"
AUTH = {"Authorization": "Bearer a-long-secret-token-1234"}


def sample_clip(n: int) -> tuple[Path, Transcript]:
    manifest = json.loads((SAMPLE / "manifest.json").read_text(encoding="utf-8"))
    sentence = manifest["sentences"][n]
    words = [Word(w["text"], w["startMs"] / 1000, w["endMs"] / 1000)
             for w in sentence["words"]]
    speech = [(words[0].start, words[-1].end)]
    return SAMPLE / sentence["audio"], Transcript(
        words, speech, sentence["durationMs"] / 1000, "en")


@pytest.fixture
def client(tmp_path):
    _, transcript = sample_clip(0)
    app = create_app(
        tmp_path / "data", "a-long-secret-token-1234",
        transcribe=lambda _wav: transcript,
        catalog=[{"id": "gb", "title": "Gettysburg sample", "source": "LibriVox",
                  "license": "Public domain", "url": "https://example.invalid/x.mp3",
                  "minutes": 1}],
        fetch=lambda _url, dest: (dest.parent.mkdir(parents=True, exist_ok=True),
                                  shutil.copy(sample_clip(0)[0], dest), dest)[2])
    return TestClient(app, client=("127.0.0.1", 50000), headers=AUTH)


def wait_done(client, job_id):
    for _ in range(100):
        job = client.get(f"/jobs/{job_id}").json()
        if job["state"] in ("done", "failed"):
            return job
        time.sleep(0.1)
    raise AssertionError("job did not finish")


def test_uploaded_file_becomes_a_pack_the_app_parser_accepts(client):
    path, _ = sample_clip(0)
    with path.open("rb") as f:
        resp = client.post("/jobs", files={"file": ("shared.mp3", f, "audio/mpeg")},
                           data={"title": "Shared reading"})
    assert resp.status_code == 202
    job = wait_done(client, resp.json()["id"])
    assert job["state"] == "done", job
    manifest = client.get(f"/packs/{job['packId']}/manifest.json").json()
    validate_manifest(manifest)
    assert manifest["title"] == "Shared reading"
    assert manifest["sentences"][0]["text"].startswith("Four score and seven")
    clip = client.get(f"/packs/{job['packId']}/clips/001.mp3")
    assert clip.status_code == 200 and len(clip.content) > 1000
    assert [p["id"] for p in client.get("/packs").json()] == [job["packId"]]


def test_video_file_becomes_a_pack_of_audio_only_clips(client, tmp_path):
    path, _ = sample_clip(0)
    video = tmp_path / "talk.mp4"
    subprocess.run(
        ["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=c=blue:s=320x240:d=9.8",
         "-i", str(path), "-shortest", "-c:v", "libx264", "-c:a", "aac", str(video)],
        check=True)
    with video.open("rb") as f:
        resp = client.post("/jobs", files={"file": ("talk.mp4", f, "video/mp4")})
    job = wait_done(client, resp.json()["id"])
    assert job["state"] == "done", job
    clip = client.get(f"/packs/{job['packId']}/clips/001.mp3").content
    out = tmp_path / "clip.mp3"
    out.write_bytes(clip)
    streams = subprocess.run(
        ["ffprobe", "-v", "error", "-show_entries", "stream=codec_type",
         "-of", "csv=p=0", str(out)], capture_output=True, text=True).stdout.split()
    assert streams == ["audio"]


def test_file_without_audio_fails_with_a_sentence_the_phone_can_read(client, tmp_path):
    silent = tmp_path / "picture.mp4"
    subprocess.run(
        ["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=c=red:s=320x240:d=2",
         "-c:v", "libx264", str(silent)], check=True)
    with silent.open("rb") as f:
        resp = client.post("/jobs", files={"file": ("picture.mp4", f, "video/mp4")})
    job = wait_done(client, resp.json()["id"])
    assert job["state"] == "failed"
    assert job["message"] == "the file has no audio track"
    assert client.get("/packs").json() == []


def test_library_item_processes_and_is_marked_done(client):
    assert client.get("/library").json()[0]["packId"] is None
    resp = client.post("/library/gb/process")
    assert resp.status_code == 202
    job = wait_done(client, resp.json()["id"])
    assert job["state"] == "done", job
    assert client.get("/library").json()[0]["packId"] == job["packId"]
    assert client.post("/library/missing/process").status_code == 404


def test_pack_ids_that_name_a_folder_are_refused_before_any_file_is_read(client):
    # "." and ".." are plain characters to the route, so only the id check
    # stands between them and the packs folder's parent.
    for unsafe in (".", "..", "...", "a/b", "", "a b"):
        assert not _SAFE.match(unsafe), unsafe
    for safe in ("declaration-3d76e31f", "001.mp3", "my_pack-1"):
        assert _SAFE.match(safe), safe


def test_documentation_routes_are_not_served(client):
    # FastAPI's /docs, /redoc and /openapi.json sit outside the token guard,
    # so they are switched off rather than guarded.
    for path in ("/docs", "/redoc", "/openapi.json"):
        assert client.get(path).status_code == 404, path


def test_recording_copies_are_deleted_when_the_job_ends(client, tmp_path):
    silent = tmp_path / "picture.mp4"
    subprocess.run(
        ["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=c=red:s=320x240:d=2",
         "-c:v", "libx264", str(silent)], check=True)
    with silent.open("rb") as f:
        failed = client.post("/jobs", files={"file": ("picture.mp4", f, "video/mp4")})
    assert wait_done(client, failed.json()["id"])["state"] == "failed"
    done = wait_done(client, client.post("/library/gb/process").json()["id"])
    assert done["state"] == "done"
    data = tmp_path / "data"
    assert list((data / "uploads").iterdir()) == []
    assert list((data / "downloads").iterdir()) == []
