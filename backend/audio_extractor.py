"""YouTube audio extraction and overlapping chunking utilities."""

from dataclasses import dataclass
import json
import logging
from pathlib import Path
import shutil
import subprocess
from typing import Optional

import yt_dlp

from config import Settings

logger = logging.getLogger(__name__)


class AudioExtractionError(Exception):
    """Raised when downloading or processing YouTube audio fails."""


@dataclass(frozen=True)
class VideoMetadata:
    """Metadata extracted from a YouTube video."""

    title: str
    thumbnail_url: str
    duration: int
    webpage_url: str


@dataclass(frozen=True)
class AudioChunk:
    """Represents one audio file chunk ready for Whisper transcription."""

    path: Path
    start_offset_seconds: float
    overlap_seconds: float


def _run_subprocess(cmd: list[str], error_prefix: str) -> subprocess.CompletedProcess[str]:
    """Run a subprocess command and raise AudioExtractionError on failure."""
    try:
        return subprocess.run(
            cmd,
            check=True,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
    except FileNotFoundError as exc:
        raise AudioExtractionError(
            f"{error_prefix}: Required system binary '{cmd[0]}' was not found."
        ) from exc
    except subprocess.CalledProcessError as exc:
        stderr_tail = (exc.stderr or "").strip()[-400:]
        raise AudioExtractionError(f"{error_prefix}: {stderr_tail}") from exc


def probe_audio_duration(audio_path: Path) -> float:
    """Return exact audio duration in seconds using ffprobe."""
    cmd = [
        "ffprobe",
        "-v",
        "quiet",
        "-print_format",
        "json",
        "-show_format",
        str(audio_path),
    ]
    result = _run_subprocess(cmd, "Failed to inspect audio duration")
    try:
        payload = json.loads(result.stdout)
        return float(payload["format"]["duration"])
    except (KeyError, ValueError, json.JSONDecodeError) as exc:
        raise AudioExtractionError("Could not parse audio duration from ffprobe.") from exc


def _convert_to_16k_mono_mp3(source_path: Path, target_path: Path) -> None:
    """Convert any audio container to 16 kHz mono MP3 at 64 kbps."""
    cmd = [
        "ffmpeg",
        "-y",
        "-i",
        str(source_path),
        "-vn",
        "-ar",
        "16000",
        "-ac",
        "1",
        "-b:a",
        "64k",
        "-f",
        "mp3",
        str(target_path),
    ]
    _run_subprocess(cmd, "Failed to convert audio to 16 kHz mono MP3")


def _split_audio_with_overlap(
    mp3_path: Path,
    job_dir: Path,
    total_duration: float,
    max_chunk_bytes: int,
    max_chunk_duration: int,
    overlap_seconds: int,
) -> list[AudioChunk]:
    """Split an MP3 into overlapping chunks under the Groq size limit."""
    file_size = mp3_path.stat().st_size
    if file_size <= max_chunk_bytes and total_duration <= max_chunk_duration:
        return [AudioChunk(path=mp3_path, start_offset_seconds=0.0, overlap_seconds=0.0)]

    # Estimate safe chunk duration based on actual bitrate, capped by max_chunk_duration
    bytes_per_sec = max(file_size / max(total_duration, 1.0), 1024.0)
    safe_duration_by_size = int((max_chunk_bytes * 0.90) / bytes_per_sec)
    chunk_duration = max(60, min(max_chunk_duration, safe_duration_by_size))

    chunks: list[AudioChunk] = []
    start = 0.0
    index = 0

    while start < total_duration:
        actual_start = max(0.0, start - (overlap_seconds if index > 0 else 0))
        actual_overlap = float(overlap_seconds) if index > 0 else 0.0
        segment_len = min(chunk_duration + actual_overlap, total_duration - actual_start)

        chunk_path = job_dir / f"chunk_{index:03d}.mp3"
        cmd = [
            "ffmpeg",
            "-y",
            "-ss",
            f"{actual_start:.3f}",
            "-t",
            f"{segment_len:.3f}",
            "-i",
            str(mp3_path),
            "-ar",
            "16000",
            "-ac",
            "1",
            "-b:a",
            "64k",
            "-f",
            "mp3",
            str(chunk_path),
        ]
        _run_subprocess(cmd, f"Failed to split audio chunk {index}")
        chunks.append(
            AudioChunk(
                path=chunk_path,
                start_offset_seconds=actual_start,
                overlap_seconds=actual_overlap,
            )
        )

        next_start = start + chunk_duration
        if next_start >= total_duration - 1.0:
            break
        start = next_start
        index += 1

    return chunks


def extract_youtube_audio(
    url: str,
    job_id: str,
    settings: Settings,
) -> tuple[VideoMetadata, list[AudioChunk], Path]:
    """
    Download audio from YouTube, normalize to 16 kHz mono MP3, and split into
    overlapping chunks if needed.

    Returns (metadata, audio_chunks, job_dir).
    """
    job_dir = settings.temp_audio_dir / job_id
    job_dir.mkdir(parents=True, exist_ok=True)

    raw_template = str(job_dir / "source.%(ext)s")
    ydl_opts = {
        "format": "bestaudio/best",
        "outtmpl": raw_template,
        "noplaylist": True,
        "quiet": True,
        "no_warnings": True,
        "retries": 3,
        "fragment_retries": 3,
        "socket_timeout": 30,
    }

    try:
        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            info = ydl.extract_info(url, download=True)
    except yt_dlp.utils.DownloadError as exc:
        msg = str(exc)
        if "Private video" in msg:
            raise AudioExtractionError("This YouTube video is private and cannot be accessed.") from exc
        if "Video unavailable" in msg:
            raise AudioExtractionError("This YouTube video is unavailable or has been removed.") from exc
        if "Sign in" in msg or "age" in msg.lower():
            raise AudioExtractionError("This video requires sign-in or age verification on YouTube.") from exc
        raise AudioExtractionError(f"Could not download YouTube audio: {msg}") from exc
    except Exception as exc:
        raise AudioExtractionError(f"Unexpected error while fetching YouTube video: {exc}") from exc

    if not info:
        raise AudioExtractionError("No video information was returned by YouTube.")

    downloaded_files = [
        p for p in job_dir.iterdir() if p.is_file() and p.name.startswith("source.")
    ]
    if not downloaded_files:
        raise AudioExtractionError("Audio download completed, but no audio file was found.")

    source_audio = downloaded_files[0]
    normalized_mp3 = job_dir / "audio_16k.mp3"
    _convert_to_16k_mono_mp3(source_audio, normalized_mp3)

    # Remove original container immediately to save disk space on free-tier hosting
    source_audio.unlink(missing_ok=True)

    duration_float = probe_audio_duration(normalized_mp3)
    metadata = VideoMetadata(
        title=str(info.get("title") or "Untitled YouTube Video").strip(),
        thumbnail_url=str(info.get("thumbnail") or ""),
        duration=int(info.get("duration") or round(duration_float)),
        webpage_url=str(info.get("webpage_url") or url),
    )

    chunks = _split_audio_with_overlap(
        mp3_path=normalized_mp3,
        job_dir=job_dir,
        total_duration=duration_float,
        max_chunk_bytes=settings.max_chunk_bytes,
        max_chunk_duration=settings.max_chunk_duration_seconds,
        overlap_seconds=settings.chunk_overlap_seconds,
    )

    logger.info(
        "Extracted audio for job %s: duration=%ss, chunks=%d",
        job_id,
        metadata.duration,
        len(chunks),
    )
    return metadata, chunks, job_dir


def cleanup_job_audio(job_dir: Optional[Path]) -> None:
    """Safely remove temporary audio files for a job."""
    if job_dir and job_dir.exists():
        shutil.rmtree(job_dir, ignore_errors=True)
