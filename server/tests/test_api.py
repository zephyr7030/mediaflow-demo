from __future__ import annotations

import uuid
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.config import Settings, load_settings
from app.main import create_app
from app.seed import seed_database


def _build_seeded_env(tmp_path: Path) -> tuple[Path, Path]:
    media_dir = tmp_path / "media"
    (media_dir / "videos").mkdir(parents=True)
    (media_dir / "audio").mkdir(parents=True)
    (media_dir / "covers").mkdir(parents=True)

    sample_bytes = bytes(range(256)) * 16  # 4096 bytes
    for i in range(1, 7):
        (media_dir / "videos" / f"sample_{i:02d}_720p.mp4").write_bytes(sample_bytes)
        (media_dir / "videos" / f"sample_{i:02d}_360p.mp4").write_bytes(sample_bytes[:2048])
        (media_dir / "covers" / f"sample_{i:02d}.jpg").write_bytes(b"jpg")
    for i in range(1, 4):
        (media_dir / "audio" / f"track_{i:02d}.m4a").write_bytes(sample_bytes[:2048])
        (media_dir / "covers" / f"audio_{i:02d}.jpg").write_bytes(b"jpg")

    db_path = tmp_path / "demo.db"
    seed_database(db_path, media_dir)
    seed_database(db_path, media_dir)
    return media_dir, db_path


@pytest.fixture()
def client(tmp_path: Path) -> TestClient:
    media_dir, db_path = _build_seeded_env(tmp_path)
    cfg = Settings(
        app_env="dev",
        host="127.0.0.1",
        port=8090,
        media_dir=media_dir,
        db_path=db_path,
    )
    app = create_app(cfg)
    with TestClient(app) as tc:
        yield tc


def test_health(client: TestClient) -> None:
    r = client.get("/api/health")
    assert r.status_code == 200
    assert r.json() == {"status": "ok"}


def test_feed_pagination_30_unique_items(client: TestClient) -> None:
    seen: list[str] = []
    cursor = None
    pages = 0
    while True:
        params = {"limit": 10}
        if cursor:
            params["cursor"] = cursor
        r = client.get("/api/feed", params=params)
        assert r.status_code == 200
        data = r.json()
        pages += 1
        for item in data["items"]:
            seen.append(item["id"])
            assert item["media_path"].startswith("/media/videos/")
            assert item["media_path_low"].startswith("/media/videos/")
            assert item["cover_path"].startswith("/media/covers/")
            assert item["width"] == 720
            assert item["height"] == 1280
        cursor = data["next_cursor"]
        if not cursor:
            break

    assert pages == 3
    assert len(seen) == 30
    assert len(set(seen)) == 30


def test_invalid_cursor_returns_400(client: TestClient) -> None:
    r = client.get("/api/feed", params={"cursor": "not-a-valid-cursor"})
    assert r.status_code == 400


def test_idempotent_like_put_and_delete(client: TestClient) -> None:
    user = str(uuid.uuid4())
    headers = {"X-Demo-User": user}

    base = client.get("/api/media/video_010", headers=headers).json()
    assert base["is_liked"] is False
    start_count = base["like_count"]

    for _ in range(5):
        r = client.put("/api/media/video_010/like", headers=headers)
        assert r.status_code == 200
        body = r.json()
        assert body["is_liked"] is True
        assert body["like_count"] == start_count + 1

    for _ in range(3):
        r = client.delete("/api/media/video_010/like", headers=headers)
        assert r.status_code == 200
        body = r.json()
        assert body["is_liked"] is False
        assert body["like_count"] == start_count


def test_comment_dedup_by_client_id(client: TestClient) -> None:
    cid = str(uuid.uuid4())
    payload = {
        "client_id": cid,
        "author_name": "Tester",
        "content": "Hello idempotent world",
    }
    r1 = client.post("/api/media/video_010/comments", json=payload)
    assert r1.status_code == 201
    r2 = client.post("/api/media/video_010/comments", json=payload)
    assert r2.status_code == 200
    assert r1.json()["id"] == r2.json()["id"]

    listing = client.get("/api/media/video_010/comments")
    assert listing.status_code == 200
    ids = [c["id"] for c in listing.json()["items"]]
    assert ids.count(r1.json()["id"]) == 1


def test_media_range_returns_206_and_1024_bytes(client: TestClient) -> None:
    r = client.get("/media/videos/sample_01_720p.mp4", headers={"Range": "bytes=0-1023"})
    assert r.status_code == 206
    assert len(r.content) == 1024
    assert r.headers.get("content-range", "").startswith("bytes 0-1023/")


def test_dev_drop_like_response_executes_write(client: TestClient) -> None:
    user = str(uuid.uuid4())
    headers = {"X-Demo-User": user}

    cfg_r = client.post("/api/_dev/netsim", json={"drop_like_response": 1})
    assert cfg_r.status_code == 200

    r_drop = client.put("/api/media/video_011/like", headers=headers)
    assert r_drop.status_code == 503

    detail = client.get("/api/media/video_011", headers=headers).json()
    assert detail["is_liked"] is True


def test_seeded_likes_and_comments(client: TestClient) -> None:
    items = client.get("/api/feed", params={"limit": 30}).json()["items"]
    assert all(it["like_count"] > 0 and it["comment_count"] > 0 for it in items)

    # The first video has a second page of comments; the fixture seeds twice, so no duplicates.
    first = client.get("/api/media/video_001/comments").json()
    assert len(first["items"]) == 20
    second = client.get(
        "/api/media/video_001/comments", params={"cursor": first["next_cursor"]}
    ).json()
    ids = [c["id"] for c in first["items"] + second["items"]]
    assert len(ids) == len(set(ids)) == 26


def test_audio_list(client: TestClient) -> None:
    r = client.get("/api/audio")
    assert r.status_code == 200
    data = r.json()
    assert len(data["items"]) == 3
    assert all(it["media_type"] == "audio" for it in data["items"])


def test_env_host_and_port_loaded(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("HOST", "0.0.0.0")
    monkeypatch.setenv("PORT", "18095")
    cfg = load_settings()
    assert cfg.host == "0.0.0.0"
    assert cfg.port == 18095


def test_prod_hides_netsim_and_enforces_read_only_and_rate_limit(tmp_path: Path) -> None:
    media_dir, db_path = _build_seeded_env(tmp_path)
    user = str(uuid.uuid4())
    headers = {"X-Demo-User": user}

    # 1. Prod mode hides /api/_dev/netsim (404), serves /media Range (206), and enforces rate limit
    prod_cfg = Settings(
        app_env="prod",
        host="127.0.0.1",
        port=8090,
        media_dir=media_dir,
        db_path=db_path,
        serve_media=True,
        read_only=False,
        rate_limit_per_min=2,
    )
    with TestClient(create_app(prod_cfg)) as tc:
        assert tc.get("/api/_dev/netsim").status_code == 404
        assert tc.get("/media/videos/sample_01_720p.mp4", headers={"Range": "bytes=0-511"}).status_code == 206
        assert tc.put("/api/media/video_001/like", headers=headers).status_code == 200
        assert tc.delete("/api/media/video_001/like", headers=headers).status_code == 200
        limited = tc.put("/api/media/video_001/like", headers=headers)
        assert limited.status_code == 429
        assert int(limited.headers["Retry-After"]) >= 1

    # 2. Read-only mode blocks writes with 403 while reads remain 200
    ro_cfg = Settings(
        app_env="prod",
        host="127.0.0.1",
        port=8090,
        media_dir=media_dir,
        db_path=db_path,
        read_only=True,
    )
    with TestClient(create_app(ro_cfg)) as tc:
        assert tc.get("/api/feed").status_code == 200
        assert tc.put("/api/media/video_001/like", headers=headers).status_code == 403
        assert tc.post(
            "/api/media/video_001/comments",
            json={"client_id": str(uuid.uuid4()), "author_name": "A", "content": "B"},
        ).status_code == 403
