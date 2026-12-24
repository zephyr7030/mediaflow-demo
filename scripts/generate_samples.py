#!/usr/bin/env python3
"""Generate royalty-free synthetic sample media using FFmpeg.

Outputs under server/media/ (ignored by git):
- 6 vertical videos, each in 720x1280 (~1.9 Mbps total) and 360x640 (~480 kbps total),
  encoded with H.264 + AAC + faststart using animated testsrc2 + distinct hue shifts + temporal
  grain so hardware decoders face realistic 720p30 bitrates and weak-network auto-downgrade
  triggers reliably.
- 6 matching JPG video covers
- 3 M4A synthesized audio tracks (24s each) + 3 JPG audio covers
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MEDIA_DIR = ROOT / "server" / "media"

# (index, hue_degrees, sine_freq_hz)
VIDEO_SPECS = [
    ("01", 0, 262),    # C4
    ("02", 60, 330),   # E4
    ("03", 120, 392),  # G4
    ("04", 180, 440),  # A4
    ("05", 240, 523),  # C5
    ("06", 300, 587),  # D5
]

AUDIO_SPECS = [
    ("01", "0x263238", 294),  # D4
    ("02", "0x37474F", 349),  # F4
    ("03", "0x455A64", 494),  # B4
]

MIN_REALISTIC_720P_BYTES = 1_500_000


def _run(cmd: list[str]) -> None:
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if proc.returncode != 0:
        raise RuntimeError(f"Command failed: {' '.join(cmd)}\n{proc.stderr}")


def _generate_video_pair(
    idx: str,
    hue_deg: int,
    freq: int,
    videos_dir: Path,
    covers_dir: Path,
    force: bool,
) -> None:
    out_720 = videos_dir / f"sample_{idx}_720p.mp4"
    out_360 = videos_dir / f"sample_{idx}_360p.mp4"
    cover = covers_dir / f"sample_{idx}.jpg"

    needs_regen = (
        force
        or not out_720.exists()
        or out_720.stat().st_size < MIN_REALISTIC_720P_BYTES
    )

    vf_720 = (
        f"testsrc2=s=720x1280:r=30:d=12,"
        f"hue=h={hue_deg}:s=1.25,"
        f"noise=alls=14:allf=t,"
        f"drawbox=x=60:y=1140:w=600:h=18:color=black@0.45:t=fill,"
        f"drawbox=x=60:y=1140:w=t*50:h=18:color=white@0.92:t=fill"
    )
    af = f"sine=frequency={freq}:duration=12,volume=0.25"

    if needs_regen:
        print(f"Generating {out_720.name} (~1.9 Mbps 720p30) ...")
        _run([
            "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
            "-f", "lavfi", "-i", vf_720,
            "-f", "lavfi", "-i", af,
            "-c:v", "libx264", "-preset", "veryfast",
            "-b:v", "1800k", "-minrate", "1600k", "-maxrate", "2100k", "-bufsize", "3600k",
            "-g", "60", "-pix_fmt", "yuv420p",
            "-c:a", "aac", "-b:a", "128k",
            "-movflags", "+faststart",
            str(out_720),
        ])

    if needs_regen or not out_360.exists():
        print(f"Generating {out_360.name} (~480 kbps 360p30) ...")
        _run([
            "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
            "-i", str(out_720),
            "-vf", "scale=360:640",
            "-c:v", "libx264", "-preset", "veryfast",
            "-b:v", "420k", "-maxrate", "520k", "-bufsize", "1000k",
            "-g", "60", "-pix_fmt", "yuv420p",
            "-c:a", "aac", "-b:a", "64k",
            "-movflags", "+faststart",
            str(out_360),
        ])

    if needs_regen or not cover.exists():
        print(f"Generating {cover.name} ...")
        _run([
            "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
            "-ss", "00:00:02",
            "-i", str(out_720),
            "-frames:v", "1", "-q:v", "3",
            str(cover),
        ])


def _generate_audio(
    idx: str,
    color: str,
    freq: int,
    audio_dir: Path,
    covers_dir: Path,
    force: bool,
) -> None:
    out_audio = audio_dir / f"track_{idx}.m4a"
    cover = covers_dir / f"audio_{idx}.jpg"
    if force or not out_audio.exists():
        print(f"Generating {out_audio.name} ...")
        af = f"sine=frequency={freq}:duration=24,volume=0.25"
        _run([
            "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
            "-f", "lavfi", "-i", af,
            "-c:a", "aac", "-b:a", "96k",
            "-movflags", "+faststart",
            str(out_audio),
        ])
    if force or not cover.exists():
        print(f"Generating {cover.name} ...")
        vf = (
            f"color=c={color}:s=600x600:d=1,"
            f"drawbox=x=120:y=120:w=360:h=360:color=white@0.25:t=8,"
            f"drawbox=x=260:y=260:w=80:h=80:color=white@0.85:t=fill"
        )
        _run([
            "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
            "-f", "lavfi", "-i", vf,
            "-frames:v", "1", "-q:v", "3",
            str(cover),
        ])


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate royalty-free test media samples.")
    parser.add_argument("--force", action="store_true", help="Regenerate all sample files.")
    args = parser.parse_args()

    if shutil.which("ffmpeg") is None:
        print("Error: ffmpeg not found in PATH.", file=sys.stderr)
        return 1

    videos_dir = MEDIA_DIR / "videos"
    audio_dir = MEDIA_DIR / "audio"
    covers_dir = MEDIA_DIR / "covers"
    videos_dir.mkdir(parents=True, exist_ok=True)
    audio_dir.mkdir(parents=True, exist_ok=True)
    covers_dir.mkdir(parents=True, exist_ok=True)

    for idx, hue_deg, freq in VIDEO_SPECS:
        _generate_video_pair(idx, hue_deg, freq, videos_dir, covers_dir, args.force)
    for idx, color, freq in AUDIO_SPECS:
        _generate_audio(idx, color, freq, audio_dir, covers_dir, args.force)

    print(f"Done. Generated samples under {MEDIA_DIR}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
