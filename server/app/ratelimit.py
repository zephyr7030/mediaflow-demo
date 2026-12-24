from __future__ import annotations

import math
import threading
import time
from collections import deque

from fastapi import HTTPException, Request


class WriteGuard:
    """Enforces optional READ_ONLY mode and per-IP sliding-window write rate limiting."""

    def __init__(self, *, read_only: bool, limit_per_min: int, trust_proxy_headers: bool) -> None:
        self.read_only = read_only
        self.limit_per_min = max(0, limit_per_min)
        self.trust_proxy_headers = trust_proxy_headers
        self._lock = threading.Lock()
        self._hits: dict[str, deque[float]] = {}

    def client_ip(self, request: Request) -> str:
        if self.trust_proxy_headers:
            xff = request.headers.get("x-forwarded-for")
            if xff:
                first = xff.split(",")[0].strip()
                if first:
                    return first
        return request.client.host if request.client else "unknown"

    def check_write(self, request: Request) -> None:
        if self.read_only:
            raise HTTPException(status_code=403, detail="Server is in read-only mode")
        if self.limit_per_min <= 0:
            return

        ip = self.client_ip(request)
        now = time.monotonic()
        window = 60.0

        with self._lock:
            q = self._hits.get(ip)
            if q is None:
                q = deque()
                self._hits[ip] = q
            while q and (now - q[0]) >= window:
                q.popleft()
            if len(q) >= self.limit_per_min:
                retry_after = max(1, math.ceil(window - (now - q[0])))
                raise HTTPException(
                    status_code=429,
                    detail="Rate limit exceeded",
                    headers={"Retry-After": str(retry_after)},
                )
            q.append(now)
