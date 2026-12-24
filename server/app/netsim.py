from __future__ import annotations

import asyncio
import mimetypes
import re
import threading
from collections.abc import AsyncIterator
from pathlib import Path

from fastapi import HTTPException
from starlette.responses import StreamingResponse

_RANGE_RE = re.compile(r"^bytes=(\d*)-(\d*)$")


class NetSimState:
    """Dev-only runtime weak-network simulation controller."""

    def __init__(self, latency_ms: int = 0, kbps: int = 0, drop_like_response: int = 0) -> None:
        self._lock = threading.Lock()
        self.latency_ms = max(0, latency_ms)
        self.kbps = max(0, kbps)
        self.drop_like_response = max(0, drop_like_response)

    def snapshot(self) -> dict[str, int]:
        with self._lock:
            return {
                "latency_ms": self.latency_ms,
                "kbps": self.kbps,
                "drop_like_response": self.drop_like_response,
            }

    def update(
        self,
        *,
        latency_ms: int | None = None,
        kbps: int | None = None,
        drop_like_response: int | None = None,
    ) -> dict[str, int]:
        with self._lock:
            if latency_ms is not None:
                self.latency_ms = max(0, latency_ms)
            if kbps is not None:
                self.kbps = max(0, kbps)
            if drop_like_response is not None:
                self.drop_like_response = max(0, drop_like_response)
            return {
                "latency_ms": self.latency_ms,
                "kbps": self.kbps,
                "drop_like_response": self.drop_like_response,
            }

    def consume_drop_like(self) -> bool:
        with self._lock:
            if self.drop_like_response > 0:
                self.drop_like_response -= 1
                return True
            return False


async def maybe_delay(state: NetSimState, is_dev: bool) -> None:
    if not is_dev:
        return
    ms = state.snapshot()["latency_ms"]
    if ms > 0:
        await asyncio.sleep(ms / 1000.0)


def throttled_file_response(
    file_path: Path,
    range_header: str | None,
    kbps: int,
) -> StreamingResponse:
    """Serve a file with HTTP Range (206) support and optional bandwidth throttling."""
    if not file_path.is_file():
        raise HTTPException(status_code=404, detail="Media file not found")

    total = file_path.stat().st_size
    start = 0
    end = total - 1
    status_code = 200

    if range_header:
        m = _RANGE_RE.match(range_header.strip())
        if not m:
            raise HTTPException(status_code=416, detail="Invalid Range header")
        s_raw, e_raw = m.group(1), m.group(2)
        if s_raw == "" and e_raw == "":
            raise HTTPException(status_code=416, detail="Empty Range header")
        if s_raw == "":
            suffix = int(e_raw)
            start = max(0, total - suffix)
            end = total - 1
        else:
            start = int(s_raw)
            end = int(e_raw) if e_raw != "" else total - 1
        if start >= total or end < start:
            raise HTTPException(
                status_code=416,
                detail="Range Not Satisfiable",
                headers={"Content-Range": f"bytes */{total}"},
            )
        end = min(end, total - 1)
        status_code = 206

    content_length = end - start + 1
    media_type, _ = mimetypes.guess_type(str(file_path))
    if media_type is None:
        media_type = "application/octet-stream"

    chunk_size = 16 * 1024
    bytes_per_sec = max(1024.0, (kbps * 1000.0) / 8.0)

    async def stream() -> AsyncIterator[bytes]:
        remaining = content_length
        with file_path.open("rb") as f:
            f.seek(start)
            while remaining > 0:
                to_read = min(chunk_size, remaining)
                chunk = f.read(to_read)
                if not chunk:
                    break
                remaining -= len(chunk)
                yield chunk
                if kbps > 0:
                    await asyncio.sleep(len(chunk) / bytes_per_sec)

    headers = {
        "Accept-Ranges": "bytes",
        "Content-Length": str(content_length),
    }
    if status_code == 206:
        headers["Content-Range"] = f"bytes {start}-{end}/{total}"

    return StreamingResponse(stream(), status_code=status_code, media_type=media_type, headers=headers)
