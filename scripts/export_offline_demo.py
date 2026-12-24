"""Export the seeded API data and sample media into client/assets/demo for OFFLINE_DEMO builds.

Run from the repo root with the server's Python, after scripts/generate_samples.py.
"""

from __future__ import annotations

import json
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "server"))

from fastapi.testclient import TestClient  # noqa: E402

from app.config import Settings  # noqa: E402
from app.main import create_app  # noqa: E402
from app.seed import seed_database  # noqa: E402

MEDIA_DIR = ROOT / "server" / "media"
OUT_DIR = ROOT / "client" / "assets" / "demo"


def _all_pages(client: TestClient, path: str) -> list[dict]:
    items: list[dict] = []
    cursor = None
    while True:
        res = client.get(path, params={"limit": 30, **({"cursor": cursor} if cursor else {})})
        res.raise_for_status()
        page = res.json()
        items += page["items"]
        cursor = page["next_cursor"]
        if not cursor:
            return items


def main() -> int:
    media_files = [p for p in MEDIA_DIR.rglob("*") if p.suffix in (".mp4", ".m4a", ".jpg")]
    if not media_files:
        print("No media found. Run scripts/generate_samples.py first.", file=sys.stderr)
        return 1

    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
        db_path = Path(tmp) / "demo.db"
        seed_database(db_path, MEDIA_DIR)
        settings = Settings(
            app_env="dev", host="127.0.0.1", port=0, media_dir=MEDIA_DIR, db_path=db_path
        )
        with TestClient(create_app(settings)) as client:
            videos = _all_pages(client, "/api/feed")
            audio = _all_pages(client, "/api/audio")
            comments = {
                m["id"]: _all_pages(client, f"/api/media/{m['id']}/comments") for m in videos
            }

    for old in OUT_DIR.glob("*"):
        if old.name != "README.md":
            old.unlink()
    for src in media_files:
        shutil.copyfile(src, OUT_DIR / src.name)
    data = {
        "files": {p.name: p.stat().st_size for p in media_files},
        "videos": videos,
        "audio": audio,
        "comments": comments,
    }
    (OUT_DIR / "data.json").write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
    print(f"Exported {len(videos)} videos, {len(audio)} tracks, {len(media_files)} files to {OUT_DIR}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
