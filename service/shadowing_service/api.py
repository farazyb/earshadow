"""HTTP API the phone talks to."""
from __future__ import annotations

import json
import re
import shutil
import uuid
from pathlib import Path
from typing import Callable

from pydantic import BaseModel
from fastapi import Depends, FastAPI, File, Form, HTTPException, Request, UploadFile
from fastapi.responses import FileResponse

from . import library, pipeline, youtube
from .access import is_private_peer, token_ok
from .jobs import JobStore
from .transcribe import Transcriber, Transcript

MAX_UPLOAD = 2 * 1024 * 1024 * 1024
# "." and ".." match the character class but name the folder itself or its parent.
_SAFE = re.compile(r"^(?!\.+$)[A-Za-z0-9._-]+$")


class YoutubeLink(BaseModel):
    url: str


def create_app(
    data_dir: Path,
    token: str,
    transcribe: Callable[[Path], Transcript] | None = None,
    catalog: list[dict] | None = None,
    fetch: Callable[[str, Path], Path] = library.download,
    fetch_youtube: Callable[[str, Path], tuple[Path, str]] = youtube.fetch,
    update_youtube: Callable[[], str] = youtube.update,
) -> FastAPI:
    if not token:
        raise ValueError("an access token is required")
    packs_dir = data_dir / "packs"
    uploads = data_dir / "uploads"
    uploads.mkdir(parents=True, exist_ok=True)
    items = catalog if catalog is not None else library.load_catalog()
    by_id = {i["id"]: i for i in items}
    transcribe = transcribe or Transcriber().transcribe

    def run(job: dict, progress) -> str:
        if job["kind"] == "library":
            item = by_id[job["libraryId"]]
            progress("Downloading")
            source = fetch(item["url"], data_dir / "downloads" / f"{item['id']}.mp3")
            title, licence = item["title"], item["license"]
        elif job["kind"] == "youtube":
            progress("Fetching the audio from YouTube")
            folder = data_dir / "downloads" / job["id"]
            try:
                try:
                    source, title = fetch_youtube(job["url"], folder)
                except youtube.NeedsUpdate:
                    # YouTube changes break yt-dlp; the newest release usually
                    # follows the change, so update once and try again.
                    progress("Updating the YouTube downloader")
                    update_youtube()
                    progress("Fetching the audio from YouTube")
                    source, title = fetch_youtube(job["url"], folder)
            except Exception:
                shutil.rmtree(folder, ignore_errors=True)
                raise
            progress("Fetched the audio", title=title)
            licence = "Provided by the learner for their own practice"
        else:
            source = Path(job["file"])
            title = job["title"]
            licence = "Provided by the learner for their own practice"
        try:
            pack = pipeline.build_pack(
                source, packs_dir, title=title, license=licence,
                transcribe=transcribe, progress=progress)
        finally:
            # The recording is no longer needed once the job ends, success or
            # not; a library item is downloaded afresh for every job.
            source.unlink(missing_ok=True)
            if job["kind"] == "youtube":
                shutil.rmtree(data_dir / "downloads" / job["id"], ignore_errors=True)
        return pack.name

    jobs = JobStore(data_dir / "jobs", run)

    def guard(request: Request) -> None:
        if not is_private_peer(request.client.host if request.client else None):
            raise HTTPException(403, "Only private networks may use this service")
        header = request.headers.get("authorization", "")
        supplied = header[7:] if header.startswith("Bearer ") else None
        if not token_ok(supplied, token):
            raise HTTPException(401, "Missing or wrong access token")

    # FastAPI's documentation routes are plain routes the guard does not cover.
    app = FastAPI(title="Screenless shadowing processing service",
                  dependencies=[Depends(guard)],
                  docs_url=None, redoc_url=None, openapi_url=None)

    def manifest_of(pack_id: str) -> dict:
        if not _SAFE.match(pack_id):
            raise HTTPException(404)
        path = packs_dir / pack_id / "manifest.json"
        if not path.is_file():
            raise HTTPException(404, "No such pack")
        return json.loads(path.read_text(encoding="utf-8"))

    def pack_ids() -> list[str]:
        if not packs_dir.is_dir():
            return []
        return sorted(p.name for p in packs_dir.iterdir()
                      if (p / "manifest.json").is_file())

    @app.get("/health")
    def health() -> dict:
        return {"ok": True}

    @app.get("/library")
    def get_library() -> list[dict]:
        done = {j["libraryId"]: j["packId"] for j in jobs.all()
                if j["kind"] == "library" and j["state"] == "done"}
        return [{"id": i["id"], "title": i["title"], "source": i["source"],
                 "license": i["license"], "minutes": i.get("minutes"),
                 "packId": done.get(i["id"])} for i in items]

    @app.post("/library/{item_id}/process", status_code=202)
    def process_library(item_id: str) -> dict:
        if item_id not in by_id:
            raise HTTPException(404, "No such library item")
        return jobs.submit(kind="library", libraryId=item_id,
                           title=by_id[item_id]["title"])

    @app.post("/jobs", status_code=202)
    def upload(file: UploadFile = File(...), title: str = Form("")) -> dict:
        name = Path(file.filename or "recording").stem
        job_title = (title or name).strip() or "Recording"
        dest = uploads / f"{uuid.uuid4().hex[:8]}-{_SAFE_NAME(file.filename)}"
        size = 0
        with dest.open("wb") as out:
            while block := file.file.read(1 << 20):
                size += len(block)
                if size > MAX_UPLOAD:
                    out.close()
                    dest.unlink()
                    raise HTTPException(413, "File too large")
                out.write(block)
        return jobs.submit(kind="upload", file=str(dest), title=job_title)

    @app.post("/youtube", status_code=202)
    def process_youtube(link: YoutubeLink) -> dict:
        return jobs.submit(kind="youtube", url=link.url, title="YouTube video")

    @app.post("/tools/update-yt-dlp")
    def update_downloader() -> dict:
        try:
            return {"version": update_youtube()}
        except youtube.FetchError as e:
            raise HTTPException(502, str(e))

    @app.get("/jobs")
    def list_jobs() -> list[dict]:
        return jobs.all()

    @app.get("/jobs/{job_id}")
    def get_job(job_id: str) -> dict:
        job = jobs.get(job_id)
        if job is None:
            raise HTTPException(404, "No such job")
        return job

    @app.get("/packs")
    def list_packs() -> list[dict]:
        out = []
        for pid in pack_ids():
            m = manifest_of(pid)
            out.append({"id": m["id"], "title": m["title"],
                        "language": m["language"],
                        "sentences": len(m["sentences"])})
        return out

    @app.get("/packs/{pack_id}/manifest.json")
    def get_manifest(pack_id: str) -> dict:
        return manifest_of(pack_id)

    @app.get("/packs/{pack_id}/clips/{name}")
    def get_clip(pack_id: str, name: str) -> FileResponse:
        manifest_of(pack_id)
        if not _SAFE.match(name):
            raise HTTPException(404)
        path = packs_dir / pack_id / "clips" / name
        if not path.is_file():
            raise HTTPException(404, "No such clip")
        return FileResponse(path, media_type="audio/mpeg")

    return app


def _SAFE_NAME(filename: str | None) -> str:
    return re.sub(r"[^A-Za-z0-9._-]", "_", Path(filename or "recording").name)[:80]
