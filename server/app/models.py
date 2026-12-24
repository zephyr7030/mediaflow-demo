from __future__ import annotations

from pydantic import BaseModel, Field, field_validator


class MediaItemOut(BaseModel):
    id: str
    title: str
    description: str
    media_type: str
    media_path: str
    media_size: int
    media_path_low: str | None = None
    media_size_low: int | None = None
    cover_path: str
    duration_sec: float
    width: int | None = None
    height: int | None = None
    author_name: str
    like_count: int
    is_liked: bool
    comment_count: int
    created_at: str


class FeedPageOut(BaseModel):
    items: list[MediaItemOut]
    next_cursor: str | None = None


class LikeStateOut(BaseModel):
    media_id: str
    is_liked: bool
    like_count: int


class CommentCreateIn(BaseModel):
    client_id: str = Field(min_length=1, max_length=64)
    author_name: str = Field(min_length=1, max_length=32)
    content: str = Field(min_length=1, max_length=500)

    @field_validator("client_id", "author_name", "content")
    @classmethod
    def _strip_and_require(cls, v: str) -> str:
        s = v.strip()
        if not s:
            raise ValueError("Field cannot be empty or whitespace")
        return s


class CommentOut(BaseModel):
    id: int
    client_id: str
    media_id: str
    author_name: str
    content: str
    created_at: str


class CommentPageOut(BaseModel):
    items: list[CommentOut]
    next_cursor: str | None = None


class NetSimUpdateIn(BaseModel):
    latency_ms: int | None = Field(default=None, ge=0, le=30000)
    kbps: int | None = Field(default=None, ge=0, le=100000)
    drop_like_response: int | None = Field(default=None, ge=0, le=10)
