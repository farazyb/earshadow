"""Processing jobs: one worker thread, so the GPU runs one recording at a time."""
from __future__ import annotations

import json
import queue
import threading
import time
import uuid
from pathlib import Path
from typing import Callable


class JobStore:
    def __init__(self, folder: Path, run: Callable[[dict, Callable[..., None]], str]):
        self._folder = folder
        folder.mkdir(parents=True, exist_ok=True)
        self._run = run
        self._lock = threading.Lock()
        self._queue: queue.Queue[str] = queue.Queue()
        self._jobs: dict[str, dict] = {}
        for f in sorted(folder.glob("*.json")):
            job = json.loads(f.read_text(encoding="utf-8"))
            if job["state"] in ("queued", "running"):
                job.update(state="failed",
                           message="The service restarted before this finished")
                if job.get("kind") == "upload":
                    Path(job["file"]).unlink(missing_ok=True)
            self._jobs[job["id"]] = job
        threading.Thread(target=self._work, daemon=True).start()

    def submit(self, **fields) -> dict:
        job = {"id": uuid.uuid4().hex[:12], "state": "queued", "message": "Waiting",
               "packId": None, "createdAt": time.time(), **fields}
        self._update(job["id"], **job)
        self._queue.put(job["id"])
        return self.get(job["id"])

    def get(self, job_id: str) -> dict | None:
        with self._lock:
            job = self._jobs.get(job_id)
            return dict(job) if job else None

    def all(self) -> list[dict]:
        with self._lock:
            return sorted((dict(j) for j in self._jobs.values()),
                          key=lambda j: j["createdAt"], reverse=True)

    def _update(self, job_id: str, **fields) -> None:
        with self._lock:
            job = self._jobs.setdefault(job_id, {})
            job.update(fields)
            (self._folder / f"{job_id}.json").write_text(
                json.dumps(job), encoding="utf-8")

    def _work(self) -> None:
        while True:
            job_id = self._queue.get()
            self._update(job_id, state="running", message="Starting")
            try:
                pack_id = self._run(
                    self.get(job_id), lambda m, **more: self._update(job_id, message=m, **more))
                self._update(job_id, state="done", message="Done", packId=pack_id)
            except Exception as e:  # shown to the phone, which reads it aloud
                self._update(job_id, state="failed",
                             message=str(e) or type(e).__name__)
