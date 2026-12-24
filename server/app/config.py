from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

from dotenv import load_dotenv

BASE_DIR = Path(__file__).resolve().parent.parent
load_dotenv(BASE_DIR / ".env", override=False)


def _resolve_path(raw: str, default: str) -> Path:
    p = Path(raw or default)
    return p if p.is_absolute() else (BASE_DIR / p).resolve()


def _parse_bool(raw: str | None, default: bool) -> bool:
    if raw is None or raw.strip() == "":
        return default
    return raw.strip().lower() in ("1", "true", "yes", "on")


@dataclass(frozen=True)
class Settings:
    app_env: str
    host: str
    port: int
    media_dir: Path
    db_path: Path
    serve_media: bool = True
    read_only: bool = False
    rate_limit_per_min: int = 0
    trust_proxy_headers: bool = False
    sim_latency_ms: int = 0
    sim_kbps: int = 0
    sim_drop_like_response: int = 0

    @property
    def is_dev(self) -> bool:
        return self.app_env == "dev"


def load_settings() -> Settings:
    app_env = os.getenv("APP_ENV", "dev").strip().lower()
    is_dev = app_env == "dev"
    raw_rl = os.getenv("RATE_LIMIT_PER_MIN", "").strip()
    default_rl = 0 if is_dev else 60
    rate_limit = max(0, int(raw_rl)) if raw_rl else default_rl

    return Settings(
        app_env=app_env,
        host=os.getenv("HOST", "127.0.0.1").strip(),
        port=int(os.getenv("PORT", "8090")),
        media_dir=_resolve_path(os.getenv("MEDIA_DIR", ""), "./media"),
        db_path=_resolve_path(os.getenv("DB_PATH", ""), "./data/demo.db"),
        serve_media=_parse_bool(os.getenv("SERVE_MEDIA"), True),
        read_only=_parse_bool(os.getenv("READ_ONLY"), False),
        rate_limit_per_min=rate_limit,
        trust_proxy_headers=_parse_bool(os.getenv("TRUST_PROXY_HEADERS"), False),
        sim_latency_ms=max(0, int(os.getenv("SIM_LATENCY_MS", "0"))) if is_dev else 0,
        sim_kbps=max(0, int(os.getenv("SIM_KBPS", "0"))) if is_dev else 0,
        sim_drop_like_response=max(0, int(os.getenv("SIM_DROP_LIKE_RESPONSE", "0"))) if is_dev else 0,
    )
