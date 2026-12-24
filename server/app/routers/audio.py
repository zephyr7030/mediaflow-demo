from __future__ import annotations

from fastapi import APIRouter, Header, Query, Request

from app.database import get_conn
from app.models import FeedPageOut
from app.netsim import maybe_delay
from app.queries import fetch_media_page, parse_optional_uuid

router = APIRouter(prefix="/api", tags=["audio"])


@router.get("/audio", response_model=FeedPageOut)
async def get_audio(
    request: Request,
    cursor: str | None = Query(default=None),
    limit: int = Query(default=20, ge=1, le=30),
    x_demo_user: str | None = Header(default=None, alias="X-Demo-User"),
) -> FeedPageOut:
    settings = request.app.state.settings
    await maybe_delay(request.app.state.netsim, settings.is_dev)
    user_id = parse_optional_uuid(x_demo_user)
    with get_conn(settings.db_path) as conn:
        items, next_cursor = fetch_media_page(conn, "audio", cursor, limit, user_id)
    return FeedPageOut(items=items, next_cursor=next_cursor)
