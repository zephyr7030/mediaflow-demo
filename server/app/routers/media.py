from __future__ import annotations

from datetime import datetime, timezone

from fastapi import APIRouter, Header, HTTPException, Request

from app.database import get_conn
from app.models import LikeStateOut, MediaItemOut
from app.netsim import maybe_delay
from app.queries import fetch_media_by_id, parse_optional_uuid, validate_uuid_or_400

router = APIRouter(prefix="/api", tags=["media"])


def _now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


@router.get("/media/{media_id}", response_model=MediaItemOut)
async def get_media_detail(
    media_id: str,
    request: Request,
    x_demo_user: str | None = Header(default=None, alias="X-Demo-User"),
) -> MediaItemOut:
    settings = request.app.state.settings
    await maybe_delay(request.app.state.netsim, settings.is_dev)
    user_id = parse_optional_uuid(x_demo_user)
    with get_conn(settings.db_path) as conn:
        item = fetch_media_by_id(conn, media_id, user_id)
    if item is None:
        raise HTTPException(status_code=404, detail="Media not found")
    return item


@router.put("/media/{media_id}/like", response_model=LikeStateOut)
async def put_like(
    media_id: str,
    request: Request,
    x_demo_user: str | None = Header(default=None, alias="X-Demo-User"),
) -> LikeStateOut:
    settings = request.app.state.settings
    request.app.state.write_guard.check_write(request)
    await maybe_delay(request.app.state.netsim, settings.is_dev)
    user_id = validate_uuid_or_400(x_demo_user, "X-Demo-User")
    with get_conn(settings.db_path) as conn:
        exists = conn.execute("SELECT 1 FROM media WHERE id = ?", (media_id,)).fetchone()
        if exists is None:
            raise HTTPException(status_code=404, detail="Media not found")
        conn.execute(
            "INSERT OR IGNORE INTO likes (media_id, demo_user_id, created_at) VALUES (?, ?, ?)",
            (media_id, user_id, _now_iso()),
        )
        conn.commit()
        count = int(conn.execute("SELECT COUNT(*) FROM likes WHERE media_id = ?", (media_id,)).fetchone()[0])

    if settings.is_dev and request.app.state.netsim.consume_drop_like():
        raise HTTPException(status_code=503, detail="Simulated dropped like response")
    return LikeStateOut(media_id=media_id, is_liked=True, like_count=count)


@router.delete("/media/{media_id}/like", response_model=LikeStateOut)
async def delete_like(
    media_id: str,
    request: Request,
    x_demo_user: str | None = Header(default=None, alias="X-Demo-User"),
) -> LikeStateOut:
    settings = request.app.state.settings
    request.app.state.write_guard.check_write(request)
    await maybe_delay(request.app.state.netsim, settings.is_dev)
    user_id = validate_uuid_or_400(x_demo_user, "X-Demo-User")
    with get_conn(settings.db_path) as conn:
        exists = conn.execute("SELECT 1 FROM media WHERE id = ?", (media_id,)).fetchone()
        if exists is None:
            raise HTTPException(status_code=404, detail="Media not found")
        conn.execute(
            "DELETE FROM likes WHERE media_id = ? AND demo_user_id = ?",
            (media_id, user_id),
        )
        conn.commit()
        count = int(conn.execute("SELECT COUNT(*) FROM likes WHERE media_id = ?", (media_id,)).fetchone()[0])

    if settings.is_dev and request.app.state.netsim.consume_drop_like():
        raise HTTPException(status_code=503, detail="Simulated dropped like response")
    return LikeStateOut(media_id=media_id, is_liked=False, like_count=count)
