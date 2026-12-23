"""Intent (captain, SCS-7): a YouTube link shared to the app becomes a sentence
pack; the fetch uses yt-dlp "kept updatable"; "a failed fetch is reported aloud
in plain words".

Fixture: the Gettysburg sample clip stands in for the downloaded audio (the
real yt-dlp fetch needs the network and is checked by hand); the complaints are
yt-dlp's real error lines.
"""
import shutil
import time
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from shadowing_service import youtube
from shadowing_service.api import create_app
from shadowing_service.pack import validate_manifest
from test_api import AUTH, sample_clip, wait_done


@pytest.mark.parametrize("url, canonical", [
    ("https://www.youtube.com/watch?v=jNQXAC9IVRw&t=5s&list=PLx",
     "https://www.youtube.com/watch?v=jNQXAC9IVRw"),
    ("https://youtu.be/jNQXAC9IVRw?si=abc", "https://www.youtube.com/watch?v=jNQXAC9IVRw"),
    ("https://m.youtube.com/shorts/jNQXAC9IVRw", "https://www.youtube.com/watch?v=jNQXAC9IVRw"),
])
def test_share_links_become_one_watch_link(url, canonical):
    assert youtube.clean_url(url) == canonical


@pytest.mark.parametrize("url, words", [
    ("https://example.com/watch?v=jNQXAC9IVRw", "That is not a YouTube link"),
    ("file:///etc/passwd", "That is not a YouTube link"),
    ("https://www.youtube.com/@somechannel", "That YouTube link does not point to one video"),
    ("https://www.youtube.com/playlist?list=PLx", "That YouTube link does not point to one video"),
])
def test_other_links_are_refused_in_plain_words(url, words):
    with pytest.raises(youtube.FetchError, match=words):
        youtube.clean_url(url)


@pytest.mark.parametrize("stderr, words", [
    ("ERROR: [youtube] x: Private video. Sign in if you've been granted access to this video",
     "That video is private"),
    ("ERROR: [youtube] aaaaaaaaaaa: This video is unavailable", "That video is not available any more"),
    ("ERROR: [youtube] x: Join this channel to get access to members-only content",
     "That video is only for channel members"),
    ("ERROR: [youtube] x: Sign in to confirm your age. This video may be inappropriate",
     "That video needs a signed-in adult account"),
    ("ERROR: [youtube] x: Sign in to confirm you’re not a bot",
     "YouTube asked the server to prove it is not a robot"),
    ("ERROR: Unable to extract nsig function code", "YouTube has changed and the downloader needs an update"),
    ("something nobody expected", "YouTube would not give the audio of that video"),
])
def test_yt_dlp_complaints_become_one_plain_sentence(stderr, words):
    assert str(youtube.explain(stderr)) == words


@pytest.fixture
def make_client(tmp_path):
    def make(fetch_youtube, update_youtube=lambda: "2099.01.01"):
        _, transcript = sample_clip(0)
        app = create_app(tmp_path / "data", "a-long-secret-token-1234",
                         transcribe=lambda _wav: transcript, catalog=[],
                         fetch_youtube=fetch_youtube, update_youtube=update_youtube)
        return TestClient(app, client=("127.0.0.1", 50000), headers=AUTH)
    return make


def real_audio(url, folder: Path):
    folder.mkdir(parents=True, exist_ok=True)
    return Path(shutil.copy(sample_clip(0)[0], folder / "aaaaaaaaaaa.webm")), "Why we practise"


def test_shared_link_becomes_a_pack_titled_after_the_video(make_client, tmp_path):
    client = make_client(real_audio)
    resp = client.post("/youtube", json={"url": "https://youtu.be/jNQXAC9IVRw"})
    assert resp.status_code == 202
    job = wait_done(client, resp.json()["id"])
    assert job["state"] == "done", job
    assert job["title"] == "Why we practise"
    manifest = client.get(f"/packs/{job['packId']}/manifest.json").json()
    validate_manifest(manifest)
    assert manifest["title"] == "Why we practise"
    assert manifest["sentences"][0]["text"].startswith("Four score and seven")
    assert not list((tmp_path / "data" / "downloads").glob("*/*"))


def test_failed_fetch_ends_the_job_with_the_plain_words(make_client, tmp_path):
    def private(url, folder):
        folder.mkdir(parents=True)
        (folder / "half.part").write_bytes(b"x")
        raise youtube.explain("ERROR: [youtube] x: Private video. Sign in")

    client = make_client(private)
    job = wait_done(client, client.post(
        "/youtube", json={"url": "https://youtu.be/jNQXAC9IVRw"}).json()["id"])
    assert (job["state"], job["message"]) == ("failed", "That video is private")
    assert not (tmp_path / "data" / "downloads" / job["id"]).exists()


def test_a_youtube_change_updates_yt_dlp_once_and_tries_again(make_client):
    calls = {"fetch": 0, "update": 0}

    def fetch(url, folder):
        calls["fetch"] += 1
        if calls["update"] == 0:
            raise youtube.explain("ERROR: Unable to extract nsig function code")
        return real_audio(url, folder)

    def update():
        calls["update"] += 1
        return "2099.01.01"

    client = make_client(fetch, update)
    job = wait_done(client, client.post(
        "/youtube", json={"url": "https://youtu.be/jNQXAC9IVRw"}).json()["id"])
    assert job["state"] == "done", job
    assert calls == {"fetch": 2, "update": 1}


def test_a_failure_after_the_update_is_spoken_not_retried_again(make_client):
    calls = {"fetch": 0}

    def fetch(url, folder):
        calls["fetch"] += 1
        raise youtube.explain("ERROR: Unable to extract nsig function code")

    client = make_client(fetch)
    job = wait_done(client, client.post(
        "/youtube", json={"url": "https://youtu.be/jNQXAC9IVRw"}).json()["id"])
    assert job["message"] == "YouTube has changed and the downloader needs an update"
    assert calls["fetch"] == 2


def test_update_endpoint_reports_the_installed_version(make_client):
    assert make_client(real_audio).post("/tools/update-yt-dlp").json() == {"version": "2099.01.01"}


def test_the_robot_check_is_asked_again_before_the_learner_is_told(monkeypatch, tmp_path):
    # Real behaviour seen with yt-dlp 2026.03.17: the same video passed on
    # alternate requests and was refused on the others.
    answers = iter([youtube.explain("ERROR: Sign in to confirm you’re not a bot"),
                    youtube.explain("ERROR: Sign in to confirm you’re not a bot"),
                    (tmp_path / "a.webm", "A talk")])

    def once(url, folder):
        answer = next(answers)
        if isinstance(answer, Exception):
            raise answer
        return answer

    monkeypatch.setattr(youtube, "_fetch_once", once)
    assert youtube.fetch("https://youtu.be/jNQXAC9IVRw", tmp_path, pause=0)[1] == "A talk"


def test_a_robot_check_that_never_passes_is_spoken_after_three_tries(monkeypatch, tmp_path):
    tries = []

    def once(url, folder):
        tries.append(1)
        raise youtube.explain("ERROR: Sign in to confirm you’re not a bot")

    monkeypatch.setattr(youtube, "_fetch_once", once)
    with pytest.raises(youtube.FetchError, match="prove it is not a robot"):
        youtube.fetch("https://youtu.be/jNQXAC9IVRw", tmp_path, pause=0)
    assert len(tries) == 3
