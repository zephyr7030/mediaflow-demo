from __future__ import annotations

import sqlite3
from collections.abc import Generator
from contextlib import contextmanager
from pathlib import Path

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS media (
    id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    media_type TEXT NOT NULL CHECK (media_type IN ('video', 'audio')),
    file_path TEXT NOT NULL,
    file_size INTEGER NOT NULL,
    file_path_low TEXT,
    file_size_low INTEGER,
    cover_path TEXT NOT NULL,
    duration_sec REAL NOT NULL,
    width INTEGER,
    height INTEGER,
    author_name TEXT NOT NULL,
    created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_media_feed
    ON media(media_type, created_at DESC, id DESC);

CREATE TABLE IF NOT EXISTS comments (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    client_id TEXT NOT NULL UNIQUE,
    media_id TEXT NOT NULL REFERENCES media(id) ON DELETE CASCADE,
    author_name TEXT NOT NULL,
    content TEXT NOT NULL,
    created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_comments_media_id
    ON comments(media_id, id DESC);

CREATE TABLE IF NOT EXISTS likes (
    media_id TEXT NOT NULL REFERENCES media(id) ON DELETE CASCADE,
    demo_user_id TEXT NOT NULL,
    created_at TEXT NOT NULL,
    PRIMARY KEY (media_id, demo_user_id)
);
"""


def connect(db_path: Path) -> sqlite3.Connection:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(db_path), timeout=5.0, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute("PRAGMA busy_timeout=5000;")
    conn.execute("PRAGMA foreign_keys=ON;")
    return conn


def init_db(db_path: Path) -> None:
    with connect(db_path) as conn:
        conn.executescript(SCHEMA_SQL)
        conn.commit()


@contextmanager
def get_conn(db_path: Path) -> Generator[sqlite3.Connection, None, None]:
    conn = connect(db_path)
    try:
        yield conn
    finally:
        conn.close()
