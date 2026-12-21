"""The curated library: public-domain recordings the service fetches on request."""
from __future__ import annotations

import json
import shutil
import urllib.request
from pathlib import Path

CATALOG = Path(__file__).with_name("catalog.json")
MAX_BYTES = 200 * 1024 * 1024


def load_catalog(path: Path = CATALOG) -> list[dict]:
    items = json.loads(path.read_text(encoding="utf-8"))
    for item in items:
        for key in ("id", "title", "url", "license", "source"):
            if not item.get(key):
                raise ValueError(f"catalog item {item.get('id')!r} lacks {key}")
        if not item["url"].startswith("https://"):
            raise ValueError(f"catalog item {item['id']} is not https")
    return items


def download(url: str, dest: Path) -> Path:
    """Fetches a catalog URL; only catalog entries reach here, never user input."""
    dest.parent.mkdir(parents=True, exist_ok=True)
    part = dest.with_suffix(dest.suffix + ".part")
    req = urllib.request.Request(url, headers={"User-Agent": "screenless-shadowing"})
    with urllib.request.urlopen(req, timeout=60) as r, part.open("wb") as f:
        total = 0
        while block := r.read(1 << 20):
            total += len(block)
            if total > MAX_BYTES:
                part.unlink()
                raise ValueError("download is larger than the allowed size")
            f.write(block)
    shutil.move(str(part), str(dest))
    return dest
