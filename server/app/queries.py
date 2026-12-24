from __future__ import annotations

import base64
import json
import sqlite3
import uuid

from fastapi import HTTPException

from app.models import CommentOut, MediaItemOut


def validate_uuid_or_400(raw: str | None, label: str) -> str:
    if not raw:
        raise HTTPException(status_code=400, detail=f"Missing {label}")
    val = raw.strip()
    try:
        parsed = uuid.UUID(val)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=f"Invalid UUID for {label}") from exc
    return str(parsed)


def parse_optional_uuid(raw: str | None) -> str | None:
    if not raw:
        return None
    try:
        return str(uuid.UUID(raw.strip()))
    except ValueError:
        return None


def encode_media_cursor(created_at: str, media_id: str) -> str:
    payload = json.dumps({"created_at": created_at, "id": media_id}, separators=(",", ":")).encode()
    return base64.urlsafe_b64encode(payload).decode("ascii").rstrip("=")


def decode_media_cursor(token: str) -> tuple[str, str]:
    try:
        padded = token + "=" * (-len(token) % 4)
        obj = json.loads(base64.urlsafe_b64decode(padded.encode("ascii")).decode("utf-8"))
        created_at = obj["created_at"]
        media_id = obj["id"]
        if not isinstance(created_at, str) or not isinstance(media_id, str) or not created_at or not media_id:
            raise ValueError("Invalid cursor fields")
        return created_at, media_id
    except Exception as exc:
        raise HTTPException(status_code=400, detail="Invalid cursor") from exc


def encode_comment_cursor(comment_id: int) -> str:
    payload = json.dumps({"id": comment_id}, separators=(",", ":")).encode()
    return base64.urlsafe_b64encode(payload).decode("ascii").rstrip("=")


def decode_comment_cursor(token: str) -> int:
    try:
        padded = token + "=" * (-len(token) % 4)
        obj = json.loads(base64.urlsafe_b64decode(padded.encode("ascii")).decode("utf-8"))
        cid = obj["id"]
        if not isinstance(cid, int) or cid <= 0:
            raise ValueError("Invalid comment cursor")
        return cid
    except Exception as exc:
        raise HTTPException(status_code=400, detail="Invalid cursor") from exc


def row_to_media_out(row: sqlite3.Row) -> MediaItemOut:
    return MediaItemOut(
        id=row["id"],
        title=row["title"],
        description=row["description"],
        media_type=row["media_type"],
        media_path=f"/media/{row['file_path'].lstrip('/')}",
        media_size=int(row["file_size"]),
        media_path_low=f"/media/{row['file_path_low'].lstrip('/')}" if row["file_path_low"] else None,
        media_size_low=int(row["file_size_low"]) if row["file_size_low"] is not None else None,
        cover_path=f"/media/{row['cover_path'].lstrip('/')}",
        duration_sec=float(row["duration_sec"]),
        width=int(row["width"]) if row["width"] is not None else None,
        height=int(row["height"]) if row["height"] is not None else None,
        author_name=row["author_name"],
        like_count=int(row["like_count"]),
        is_liked=bool(row["is_liked"]),
        comment_count=int(row["comment_count"]),
        created_at=row["created_at"],
    )


def row_to_comment_out(row: sqlite3.Row) -> CommentOut:
    return CommentOut(
        id=int(row["id"]),
        client_id=row["client_id"],
        media_id=row["media_id"],
        author_name=row["author_name"],
        content=row["content"],
        created_at=row["created_at"],
    )


def fetch_media_page(
    conn: sqlite3.Connection,
    media_type: str,
    cursor: str | None,
    limit: int,
    demo_user_id: str | None,
) -> tuple[list[MediaItemOut], str | None]:
    user_key = demo_user_id or ""
    params: list[object] = [user_key, media_type]
    where_cursor = ""
    if cursor:
        c_ts, c_id = decode_media_cursor(cursor)
        where_cursor = "AND (m.created_at < ? OR (m.created_at = ? AND m.id < ?))"
        params.extend([c_ts, c_ts, c_id])
    params.append(limit + 1)

    sql = f"""
    SELECT
        m.*,
        (SELECT COUNT(*) FROM likes l WHERE l.media_id = m.id) AS like_count,
        EXISTS(SELECT 1 FROM likes l WHERE l.media_id = m.id AND l.demo_user_id = ?) AS is_liked,
        (SELECT COUNT(*) FROM comments c WHERE c.media_id = m.id) AS comment_count
    FROM media m
    WHERE m.media_type = ?
    {where_cursor}
    ORDER BY m.created_at DESC, m.id DESC
    LIMIT ?
    """
    rows = conn.execute(sql, params).fetchall()
    has_more = len(rows) > limit
    page_rows = rows[:limit]
    items = [row_to_media_out(r) for r in page_rows]
    next_cursor = encode_media_cursor(page_rows[-1]["created_at"], page_rows[-1]["id"]) if has_more and page_rows else None
    return items, next_cursor


def fetch_media_by_id(
    conn: sqlite3.Connection,
    media_id: str,
    demo_user_id: str | None,
) -> MediaItemOut | None:
    user_key = demo_user_id or ""
    sql = """
    SELECT
        m.*,
        (SELECT COUNT(*) FROM likes l WHERE l.media_id = m.id) AS like_count,
        EXISTS(SELECT 1 FROM likes l WHERE l.media_id = m.id AND l.demo_user_id = ?) AS is_liked,
        (SELECT COUNT(*) FROM comments c WHERE c.media_id = m.id) AS comment_count
    FROM media m
    WHERE m.id = ?
    """
    row = conn.execute(sql, (user_key, media_id)).fetchone()
    return row_to_media_out(row) if row else None
