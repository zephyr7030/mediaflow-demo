from __future__ import annotations

from datetime import datetime, timezone

from fastapi import APIRouter, HTTPException, Query, Request, Response

from app.database import get_conn
from app.models import CommentCreateIn, CommentOut, CommentPageOut
from app.netsim import maybe_delay
from app.queries import (
    decode_comment_cursor,
    encode_comment_cursor,
    row_to_comment_out,
    validate_uuid_or_400,
)

router = APIRouter(prefix="/api", tags=["comments"])


def _now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


@router.get("/media/{media_id}/comments", response_model=CommentPageOut)
async def list_comments(
    media_id: str,
    request: Request,
    cursor: str | None = Query(default=None),
    limit: int = Query(default=20, ge=1, le=50),
) -> CommentPageOut:
    settings = request.app.state.settings
    await maybe_delay(request.app.state.netsim, settings.is_dev)
    with get_conn(settings.db_path) as conn:
        exists = conn.execute("SELECT 1 FROM media WHERE id = ?", (media_id,)).fetchone()
        if exists is None:
            raise HTTPException(status_code=404, detail="Media not found")
        params: list[object] = [media_id]
        where_cursor = ""
        if cursor:
            cid = decode_comment_cursor(cursor)
            where_cursor = "AND id < ?"
            params.append(cid)
        params.append(limit + 1)
        rows = conn.execute(
            f"""
            SELECT id, client_id, media_id, author_name, content, created_at
            FROM comments
            WHERE media_id = ? {where_cursor}
            ORDER BY id DESC
            LIMIT ?
            """,
            params,
        ).fetchall()

    has_more = len(rows) > limit
    page_rows = rows[:limit]
    items = [row_to_comment_out(r) for r in page_rows]
    next_cursor = encode_comment_cursor(int(page_rows[-1]["id"])) if has_more and page_rows else None
    return CommentPageOut(items=items, next_cursor=next_cursor)


@router.post("/media/{media_id}/comments", response_model=CommentOut)
async def create_comment(
    media_id: str,
    body: CommentCreateIn,
    request: Request,
    response: Response,
) -> CommentOut:
    settings = request.app.state.settings
    request.app.state.write_guard.check_write(request)
    await maybe_delay(request.app.state.netsim, settings.is_dev)
    client_id = validate_uuid_or_400(body.client_id, "client_id")

    with get_conn(settings.db_path) as conn:
        exists = conn.execute("SELECT 1 FROM media WHERE id = ?", (media_id,)).fetchone()
        if exists is None:
            raise HTTPException(status_code=404, detail="Media not found")

        existing = conn.execute(
            "SELECT id, client_id, media_id, author_name, content, created_at FROM comments WHERE client_id = ?",
            (client_id,),
        ).fetchone()
        if existing is not None:
            if existing["media_id"] != media_id:
                raise HTTPException(status_code=409, detail="client_id already used for another media item")
            response.status_code = 200
            return row_to_comment_out(existing)

        now = _now_iso()
        cur = conn.execute(
            """
            INSERT INTO comments (client_id, media_id, author_name, content, created_at)
            VALUES (?, ?, ?, ?, ?)
            """,
            (client_id, media_id, body.author_name, body.content, now),
        )
        conn.commit()
        row = conn.execute(
            "SELECT id, client_id, media_id, author_name, content, created_at FROM comments WHERE id = ?",
            (cur.lastrowid,),
        ).fetchone()
    response.status_code = 201
    return row_to_comment_out(row)
