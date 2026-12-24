from __future__ import annotations

from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import JSONResponse
from starlette.staticfiles import StaticFiles

from app.config import Settings, load_settings
from app.database import init_db
from app.netsim import NetSimState, maybe_delay, throttled_file_response
from app.ratelimit import WriteGuard
from app.routers import audio, comments, feed, health, media


def create_app(settings: Settings | None = None) -> FastAPI:
    cfg = settings or load_settings()

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        init_db(cfg.db_path)
        cfg.media_dir.mkdir(parents=True, exist_ok=True)
        yield

    app = FastAPI(title="MediaFlow API", version="1.3.2", lifespan=lifespan)
    app.state.settings = cfg
    app.state.netsim = NetSimState(
        latency_ms=cfg.sim_latency_ms if cfg.is_dev else 0,
        kbps=cfg.sim_kbps if cfg.is_dev else 0,
        drop_like_response=cfg.sim_drop_like_response if cfg.is_dev else 0,
    )
    app.state.write_guard = WriteGuard(
        read_only=cfg.read_only,
        limit_per_min=cfg.rate_limit_per_min,
        trust_proxy_headers=cfg.trust_proxy_headers,
    )

    @app.exception_handler(Exception)
    async def _unhandled_exception_handler(request: Request, exc: Exception) -> JSONResponse:
        return JSONResponse(status_code=500, content={"detail": "Internal server error"})

    app.include_router(health.router)
    if cfg.is_dev:
        app.include_router(health.dev_router)
    app.include_router(feed.router)
    app.include_router(audio.router)
    app.include_router(media.router)
    app.include_router(comments.router)

    if cfg.serve_media:
        static_files = StaticFiles(directory=str(cfg.media_dir), check_dir=False)

        @app.get("/media/{rel_path:path}", include_in_schema=False)
        async def serve_media_files(rel_path: str, request: Request):
            if cfg.is_dev:
                await maybe_delay(app.state.netsim, True)
                kbps = app.state.netsim.snapshot()["kbps"]
                if kbps > 0:
                    base = cfg.media_dir.resolve()
                    target = (base / rel_path).resolve()
                    if not str(target).startswith(str(base)):
                        raise HTTPException(status_code=403, detail="Forbidden")
                    if not Path(target).is_file():
                        raise HTTPException(status_code=404, detail="Media file not found")
                    return throttled_file_response(target, request.headers.get("range"), kbps)
            return await static_files.get_response(rel_path, request.scope)

    return app


app = create_app()


def main() -> None:
    import uvicorn

    cfg = load_settings()
    uvicorn.run("app.main:app", host=cfg.host, port=cfg.port)


if __name__ == "__main__":
    main()
