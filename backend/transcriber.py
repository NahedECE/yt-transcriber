"""Multi-pass transcription (Groq Whisper) and verbatim verification (Gemini)."""

from dataclasses import dataclass
import logging
import re
from typing import Any

from google import genai
from google.genai import types
from groq import Groq

from audio_extractor import AudioChunk
from config import Settings

logger = logging.getLogger(__name__)

VERIFY_TAG = "[?verify]"
VERIFY_PATTERN = re.compile(r"\[\?verify\]")


class TranscriptionError(Exception):
    """Raised when Pass 1 transcription or Pass 2 verification fails."""


@dataclass(frozen=True)
class TranscriptSegment:
    """Single timestamped transcript segment."""

    start_seconds: float
    end_seconds: float
    text: str


def format_timestamp(seconds: float) -> str:
    """Format seconds as [MM:SS] or [HH:MM:SS] when >= 1 hour."""
    total_sec = max(0, int(round(seconds)))
    hours, remainder = divmod(total_sec, 3600)
    minutes, secs = divmod(remainder, 60)
    if hours > 0:
        return f"[{hours:02d}:{minutes:02d}:{secs:02d}]"
    return f"[{minutes:02d}:{secs:02d}]"


def count_flagged_items(transcript: str) -> int:
    """Count occurrences of [?verify] tags in a transcript."""
    return len(VERIFY_PATTERN.findall(transcript))


def _extract_segments_from_groq(response: Any) -> list[dict[str, Any]]:
    """Normalize Groq verbose_json response segments into plain dicts."""
    segments = getattr(response, "segments", None)
    if segments is None and isinstance(response, dict):
        segments = response.get("segments", [])

    normalized: list[dict[str, Any]] = []
    for seg in segments or []:
        if isinstance(seg, dict):
            start = float(seg.get("start", 0.0))
            end = float(seg.get("end", start))
            text = str(seg.get("text", "")).strip()
        else:
            start = float(getattr(seg, "start", 0.0))
            end = float(getattr(seg, "end", start))
            text = str(getattr(seg, "text", "")).strip()
        if text:
            normalized.append({"start": start, "end": end, "text": text})
    return normalized


def _extract_language_from_groq(response: Any, fallback: str) -> str:
    """Extract detected language string from Groq verbose_json response."""
    lang = getattr(response, "language", None)
    if lang is None and isinstance(response, dict):
        lang = response.get("language")
    if lang:
        return str(lang).strip()
    return fallback if fallback != "auto" else "unknown"


def transcribe_with_groq(
    chunks: list[AudioChunk],
    language: str,
    settings: Settings,
) -> tuple[str, str]:
    """
    Pass 1: Transcribe audio chunks using Groq whisper-large-v3 with
    temperature=0 and verbose_json timestamps, merging overlapping segments.
    """
    if not settings.groq_api_key:
        raise TranscriptionError("GROQ_API_KEY is not configured on the server.")

    client = Groq(api_key=settings.groq_api_key)
    merged_segments: list[TranscriptSegment] = []
    detected_language = language

    for idx, chunk in enumerate(chunks):
        try:
            with chunk.path.open("rb") as audio_file:
                kwargs: dict[str, Any] = {
                    "file": (chunk.path.name, audio_file.read()),
                    "model": "whisper-large-v3",
                    "temperature": 0,
                    "response_format": "verbose_json",
                    "timestamp_granularities": ["segment", "word"],
                }
                if language != "auto":
                    kwargs["language"] = language

                response = client.audio.transcriptions.create(**kwargs)
        except Exception as exc:
            raise TranscriptionError(f"Groq Whisper transcription failed on chunk {idx + 1}: {exc}") from exc

        if idx == 0:
            detected_language = _extract_language_from_groq(response, language)

        raw_segments = _extract_segments_from_groq(response)
        if not raw_segments:
            full_text = getattr(response, "text", None) or (
                response.get("text") if isinstance(response, dict) else ""
            )
            if full_text and str(full_text).strip():
                merged_segments.append(
                    TranscriptSegment(
                        start_seconds=chunk.start_offset_seconds,
                        end_seconds=chunk.start_offset_seconds,
                        text=str(full_text).strip(),
                    )
                )
            continue

        # Skip segments whose midpoint falls inside the overlap region of chunks > 0
        overlap_cutoff = chunk.overlap_seconds * 0.75 if idx > 0 else 0.0
        for seg in raw_segments:
            midpoint = (seg["start"] + seg["end"]) / 2.0
            if idx > 0 and midpoint < overlap_cutoff:
                continue

            abs_start = chunk.start_offset_seconds + seg["start"]
            abs_end = chunk.start_offset_seconds + seg["end"]
            if merged_segments and abs_start < merged_segments[-1].start_seconds:
                abs_start = merged_segments[-1].start_seconds

            merged_segments.append(
                TranscriptSegment(
                    start_seconds=abs_start,
                    end_seconds=abs_end,
                    text=seg["text"],
                )
            )

    if not merged_segments:
        raise TranscriptionError("No speech was detected in this video's audio.")

    lines = [f"{format_timestamp(seg.start_seconds)} {seg.text}" for seg in merged_segments]
    return "\n".join(lines), detected_language


def _split_transcript_for_verification(transcript: str, max_chars: int = 12000) -> list[str]:
    """Split a long transcript into newline-aligned chunks for Gemini verification."""
    lines = transcript.splitlines()
    chunks: list[str] = []
    current: list[str] = []
    current_len = 0

    for line in lines:
        line_len = len(line) + 1
        if current and current_len + line_len > max_chars:
            chunks.append("\n".join(current))
            current = [line]
            current_len = line_len
        else:
            current.append(line)
            current_len += line_len

    if current:
        chunks.append("\n".join(current))
    return chunks


def verify_with_gemini(
    raw_transcript: str,
    detected_language: str,
    video_title: str,
    settings: Settings,
) -> tuple[str, int]:
    """
    Pass 2: Verify and lightly clean the raw ASR transcript using Gemini while
    preserving every spoken word verbatim and tagging uncertain words with [?verify].
    """
    if not settings.gemini_api_key:
        raise TranscriptionError("GEMINI_API_KEY is not configured on the server.")

    client = genai.Client(api_key=settings.gemini_api_key)

    system_instruction = (
        "You are a meticulous verbatim transcript proofreader. "
        "Your job is to verify an automatic speech recognition (ASR) transcript.\n\n"
        "STRICT RULES:\n"
        "1. Keep EVERY spoken word intact. NEVER summarize, paraphrase, translate, or omit spoken words.\n"
        "2. Fix ONLY obvious spelling errors, punctuation, capitalization, and clear ASR phonetic glitches "
        "using surrounding context and the standard orthography of the spoken language.\n"
        "3. Preserve every timestamp prefix like [MM:SS] or [HH:MM:SS] exactly at the start of its line.\n"
        "4. If a word, proper noun, technical term, or phrase is genuinely ambiguous, garbled, or uncertain, "
        f"keep your best transcription and append {VERIFY_TAG} immediately after that word/phrase "
        f"(example: 'quantum entanglement {VERIFY_TAG}'). Do NOT overuse {VERIFY_TAG} on clear, normal words.\n"
        "5. Preserve the original language and script (e.g., Bangla in Bengali script, Arabic/Urdu in Arabic script, "
        "Hindi in Devanagari, Chinese, Japanese, English, etc.).\n"
        "6. Output ONLY the verified transcript lines. Do NOT add any introduction, notes, or markdown code fences."
    )

    chunks = _split_transcript_for_verification(raw_transcript)
    verified_parts: list[str] = []

    for idx, chunk_text in enumerate(chunks):
        user_prompt = (
            f"Video Title: {video_title}\n"
            f"Detected Language: {detected_language}\n"
            f"Part {idx + 1} of {len(chunks)}\n\n"
            f"Transcript to verify verbatim:\n{chunk_text}"
        )

        try:
            response = client.models.generate_content(
                model=settings.gemini_model,
                contents=user_prompt,
                config=types.GenerateContentConfig(
                    system_instruction=system_instruction,
                    temperature=0.0,
                ),
            )
            verified_text = (response.text or "").strip()
        except Exception as exc:
            raise TranscriptionError(
                f"Gemini verification failed on part {idx + 1}: {exc}"
            ) from exc

        if not verified_text:
            verified_text = chunk_text
        verified_parts.append(verified_text)

    final_transcript = "\n".join(verified_parts).strip()
    return final_transcript, count_flagged_items(final_transcript)
