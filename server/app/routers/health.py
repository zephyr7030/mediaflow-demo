from __future__ import annotations

from fastapi import APIRouter, Request

from app.models import NetSimUpdateIn

router = APIRouter(prefix="/api", tags=["health"])
dev_router = APIRouter(prefix="/api", tags=["dev"])


@router.get("/health")
async def health() -> dict[str, str]:
    return {"status": "ok"}


@dev_router.get("/_dev/netsim")
async def get_netsim(request: Request) -> dict[str, object]:
    return {"enabled": True, **request.app.state.netsim.snapshot()}


@dev_router.post("/_dev/netsim")
async def update_netsim(body: NetSimUpdateIn, request: Request) -> dict[str, object]:
    updated = request.app.state.netsim.update(
        latency_ms=body.latency_ms,
        kbps=body.kbps,
        drop_like_response=body.drop_like_response,
    )
    return {"enabled": True, **updated}
