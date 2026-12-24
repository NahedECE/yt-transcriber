"""Pydantic schemas for API requests and responses."""

from enum import Enum
from typing import Optional
from pydantic import BaseModel, Field, field_validator


class JobStep(str, Enum):
    """Pipeline execution stages."""

    QUEUED = "queued"
    EXTRACTING_AUDIO = "extracting_audio"
    TRANSCRIBING = "transcribing"
    VERIFYING = "verifying"
    EXPORTING = "exporting"
    COMPLETED = "completed"
    FAILED = "failed"


class TranscribeRequest(BaseModel):
    """Request payload for POST /transcribe and POST /transcribe/async."""

    url: str = Field(..., description="YouTube video URL")
    language: str = Field(
        default="auto",
        description="ISO-639-1 language code (e.g. 'en', 'bn', 'ar') or 'auto'",
    )
    export_docx: bool = Field(default=True, description="Generate a .docx file")
    export_pdf: bool = Field(default=True, description="Generate a .pdf file")

    @field_validator("url")
    @classmethod
    def validate_url(cls, value: str) -> str:
        cleaned = value.strip()
        if not cleaned:
            raise ValueError("YouTube URL cannot be empty.")
        if not (cleaned.startswith("http://") or cleaned.startswith("https://")):
            raise ValueError("URL must start with http:// or https://.")
        return cleaned

    @field_validator("language")
    @classmethod
    def validate_language(cls, value: str) -> str:
        cleaned = value.strip().lower()
        return cleaned or "auto"


class TranscribeResponse(BaseModel):
    """Response payload for completed transcription."""

    job_id: str
    title: str
    thumbnail_url: str = ""
    duration: int = 0
    language: str
    transcript: str
    flagged_count: int = 0
    docx_url: Optional[str] = None
    pdf_url: Optional[str] = None


class ExportRequest(BaseModel):
    """Request payload for POST /export to regenerate files after user edits."""

    title: str = Field(..., min_length=1, max_length=300)
    url: str = Field(default="")
    language: str = Field(default="auto")
    transcript: str = Field(..., min_length=1)
    export_docx: bool = Field(default=True)
    export_pdf: bool = Field(default=True)


class ExportResponse(BaseModel):
    """Response payload for POST /export."""

    job_id: str
    flagged_count: int
    docx_url: Optional[str] = None
    pdf_url: Optional[str] = None


class JobStatusResponse(BaseModel):
    """Response payload for GET /status/{job_id}."""

    job_id: str
    step: JobStep
    progress: int = Field(ge=0, le=100)
    message: str
    result: Optional[TranscribeResponse] = None
    error: Optional[str] = None
