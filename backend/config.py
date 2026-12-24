"""Application configuration loaded from environment variables."""

from functools import lru_cache
from pathlib import Path
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Runtime settings for the YouTube Transcriber backend."""

    groq_api_key: str = ""
    gemini_api_key: str = ""
    gemini_model: str = "gemini-2.5-flash"
    port: int = 8000
    cors_origins: str = "*"

    # Audio processing limits
    # Groq Whisper file limit is 25 MB; keep chunks safely under 23 MB.
    max_chunk_bytes: int = 23 * 1024 * 1024
    chunk_overlap_seconds: int = 2
    # At 64 kbps mono MP3 (~480 KB/min), 40 minutes is ~19.2 MB.
    max_chunk_duration_seconds: int = 2400

    # Storage paths relative to backend root
    base_dir: Path = Path(__file__).resolve().parent
    temp_audio_dir: Path = base_dir / "temp_audio"
    outputs_dir: Path = base_dir / "outputs"

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    @property
    def cors_origin_list(self) -> list[str]:
        """Return parsed CORS origins list."""
        raw = self.cors_origins.strip()
        if not raw or raw == "*":
            return ["*"]
        return [origin.strip() for origin in raw.split(",") if origin.strip()]


@lru_cache
def get_settings() -> Settings:
    """Return cached application settings and ensure runtime directories exist."""
    settings = Settings()
    settings.temp_audio_dir.mkdir(parents=True, exist_ok=True)
    settings.outputs_dir.mkdir(parents=True, exist_ok=True)
    return settings
