"""Entry point: `python -m shadowing_service.main`."""
from __future__ import annotations

import os
from pathlib import Path

import uvicorn

from .api import create_app


def main() -> None:
    token = os.environ.get("SHADOWING_TOKEN", "")
    if len(token) < 16:
        raise SystemExit("Set SHADOWING_TOKEN to a secret of at least 16 characters")
    app = create_app(Path(os.environ.get("DATA_DIR", "data")), token)
    uvicorn.run(app, host=os.environ.get("HOST", "0.0.0.0"),
                port=int(os.environ.get("PORT", "8765")))


if __name__ == "__main__":
    main()
