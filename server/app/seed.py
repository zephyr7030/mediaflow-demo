from __future__ import annotations

import sys
from pathlib import Path

from app.config import load_settings
from app.database import get_conn, init_db

SAMPLE_COUNT_VIDEO = 6
SAMPLE_COUNT_AUDIO = 3
VIDEO_FEED_COUNT = 30


def _file_size_or_default(media_dir: Path, rel_path: str, default: int) -> int:
    p = media_dir / rel_path
    return p.stat().st_size if p.is_file() else default


def seed_database(db_path: Path, media_dir: Path) -> None:
    init_db(db_path)

    # Deliberately repeat created_at on several groups to verify (created_at, id) cursor tie-breaking.
    timestamps = [
        "2026-12-24T10:00:00Z",
        "2026-12-24T09:00:00Z",
        "2026-12-24T08:00:00Z",
        "2026-12-24T07:00:00Z",
        "2026-12-24T06:00:00Z",
        "2026-12-24T05:00:00Z",
    ]
    authors = [
        "Demo Studio",
        "Field Notes",
        "Motion Lab",
        "Color Grid",
        "Signal Room",
        "Frame Bench",
    ]

    with get_conn(db_path) as conn:
        for i in range(1, VIDEO_FEED_COUNT + 1):
            sample_idx = ((i - 1) % SAMPLE_COUNT_VIDEO) + 1
            media_id = f"video_{i:03d}"
            file_720 = f"videos/sample_{sample_idx:02d}_720p.mp4"
            file_360 = f"videos/sample_{sample_idx:02d}_360p.mp4"
            cover = f"covers/sample_{sample_idx:02d}.jpg"
            ts = timestamps[(i - 1) // 5]  # 5 videos share each timestamp
            size_720 = _file_size_or_default(media_dir, file_720, 1_500_000)
            size_360 = _file_size_or_default(media_dir, file_360, 500_000)

            conn.execute(
                """
                INSERT INTO media (
                    id, title, description, media_type,
                    file_path, file_size, file_path_low, file_size_low,
                    cover_path, duration_sec, width, height, author_name, created_at
                ) VALUES (?, ?, ?, 'video', ?, ?, ?, ?, ?, ?, 720, 1280, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    file_size = excluded.file_size,
                    file_size_low = excluded.file_size_low
                """,
                (
                    media_id,
                    f"Sample Vertical {i:02d} (Clip {sample_idx})",
                    f"Synthetic 720p/360p vertical demo clip #{sample_idx} for feed item {i:02d}.",
                    file_720,
                    size_720,
                    file_360,
                    size_360,
                    cover,
                    12.0,
                    authors[(sample_idx - 1) % len(authors)],
                    ts,
                ),
            )

        # Initial deterministic likes & comments (idempotent via fixed PK / client_id)
        seed_users = [
            "00000000-0000-4000-8000-000000000001",
            "00000000-0000-4000-8000-000000000002",
        ]
        for i in range(1, 7):
            vid = f"video_{i:03d}"
            for u in seed_users[: (i % 2) + 1]:
                conn.execute(
                    "INSERT OR IGNORE INTO likes (media_id, demo_user_id, created_at) VALUES (?, ?, ?)",
                    (vid, u, "2026-12-24T10:05:00Z"),
                )
            conn.execute(
                """
                INSERT OR IGNORE INTO comments (client_id, media_id, author_name, content, created_at)
                VALUES (?, ?, ?, ?, ?)
                """,
                (
                    f"10000000-0000-4000-8000-{i:012d}",
                    vid,
                    "Seed Bot",
                    f"Initial sample comment for {vid}.",
                    "2026-12-24T10:06:00Z",
                ),
            )

        for i in range(1, SAMPLE_COUNT_AUDIO + 1):
            aid = f"audio_{i:03d}"
            audio_rel = f"audio/track_{i:02d}.m4a"
            cover_rel = f"covers/audio_{i:02d}.jpg"
            size_audio = _file_size_or_default(media_dir, audio_rel, 350_000)
            conn.execute(
                """
                INSERT INTO media (
                    id, title, description, media_type,
                    file_path, file_size, file_path_low, file_size_low,
                    cover_path, duration_sec, width, height, author_name, created_at
                ) VALUES (?, ?, ?, 'audio', ?, ?, NULL, NULL, ?, ?, NULL, NULL, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    file_size = excluded.file_size
                """,
                (
                    aid,
                    f"Synth Loop Track {i:02d}",
                    f"Royalty-free FFmpeg synthesized audio track #{i}.",
                    audio_rel,
                    size_audio,
                    cover_rel,
                    24.0,
                    "Tone Generator",
                    f"2026-12-24T0{9 + (i % 2)}:00:00Z" if i < 3 else "2026-12-24T08:30:00Z",
                ),
            )

        conn.commit()


def main() -> int:
    settings = load_settings()
    seed_database(settings.db_path, settings.media_dir)
    print(f"Seeded database at {settings.db_path} (media_dir={settings.media_dir})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
