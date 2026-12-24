"""FastAPI backend for YouTube audio transcription, verification, and export."""

import asyncio
import logging
from pathlib import Path
from typing import Optional
import uuid

from fastapi import BackgroundTasks, FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, JSONResponse

from audio_extractor import AudioExtractionError, cleanup_job_audio, extract_youtube_audio
from config import Settings, get_settings
from exporter import ExportError, generate_exports
from models import (
    ExportRequest,
    ExportResponse,
    JobStatusResponse,
    JobStep,
    TranscribeRequest,
    TranscribeResponse,
)
from transcriber import (
    TranscriptionError,
    count_flagged_items,
    transcribe_with_groq,
    verify_with_gemini,
)

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
)
logger = logging.getLogger(__name__)

settings: Settings = get_settings()

app = FastAPI(
    title="YouTube Verbatim Transcriber API",
    version="1.0.0",
    description="Extracts YouTube audio, transcribes via Groq Whisper, verifies verbatim with Gemini, and exports multilingual DOCX/PDF.",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origin_list,
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)

# In-memory job store for async progress polling
_jobs: dict[str, JobStatusResponse] = {}


def _build_download_url(filename: Optional[str]) -> Optional[str]:
    """Return relative API download path for a generated file."""
    if not filename:
        return None
    return f"/download/{filename}"


def _update_job(
    job_id: str,
    step: JobStep,
    progress: int,
    message: str,
    result: Optional[TranscribeResponse] = None,
    error: Optional[str] = None,
) -> None:
    """Update job state in the in-memory store."""
    _jobs[job_id] = JobStatusResponse(
        job_id=job_id,
        step=step,
        progress=progress,
        message=message,
        result=result,
        error=error,
    )


def _run_pipeline_sync(
    job_id: str,
    req: TranscribeRequest,
    track_progress: bool = False,
) -> TranscribeResponse:
    """Execute the full 4-stage transcription pipeline synchronously (in a worker thread)."""
    job_dir: Optional[Path] = None
    try:
        if track_progress:
            _update_job(
                job_id,
                JobStep.EXTRACTING_AUDIO,
                15,
                "Downloading audio from YouTube...",
            )
        metadata, chunks, job_dir = extract_youtube_audio(req.url, job_id, settings)

        if track_progress:
            _update_job(
                job_id,
                JobStep.TRANSCRIBING,
                45,
                f"Transcribing audio ({len(chunks)} chunk{'s' if len(chunks) > 1 else ''})...",
            )
        raw_transcript, detected_language = transcribe_with_groq(
            chunks=chunks,
            language=req.language,
            settings=settings,
        )

        if track_progress:
            _update_job(
                job_id,
                JobStep.VERIFYING,
                75,
                "Verifying verbatim accuracy with Gemini...",
            )
        verified_transcript, flagged_count = verify_with_gemini(
            raw_transcript=raw_transcript,
            detected_language=detected_language,
            video_title=metadata.title,
            settings=settings,
        )

        if track_progress:
            _update_job(
                job_id,
                JobStep.EXPORTING,
                90,
                "Creating DOCX & PDF files...",
            )
        docx_file, pdf_file = generate_exports(
            outputs_dir=settings.outputs_dir,
            job_id=job_id,
            title=metadata.title,
            url=metadata.webpage_url,
            language=detected_language,
            transcript=verified_transcript,
            want_docx=req.export_docx,
            want_pdf=req.export_pdf,
        )

        response = TranscribeResponse(
            job_id=job_id,
            title=metadata.title,
            thumbnail_url=metadata.thumbnail_url,
            duration=metadata.duration,
            language=detected_language,
            transcript=verified_transcript,
            flagged_count=flagged_count,
            docx_url=_build_download_url(docx_file),
            pdf_url=_build_download_url(pdf_file),
        )

        if track_progress:
            _update_job(
                job_id,
                JobStep.COMPLETED,
                100,
                "Transcription complete.",
                result=response,
            )
        return response
    finally:
        cleanup_job_audio(job_dir)


async def _run_async_job(job_id: str, req: TranscribeRequest) -> None:
    """Background task wrapper for /transcribe/async."""
    try:
        await asyncio.to_thread(_run_pipeline_sync, job_id, req, True)
    except (AudioExtractionError, TranscriptionError, ExportError) as exc:
        logger.warning("Job %s failed: %s", job_id, exc)
        _update_job(job_id, JobStep.FAILED, 100, str(exc), error=str(exc))
    except Exception as exc:
        logger.exception("Unexpected failure in job %s", job_id)
        _update_job(
            job_id,
            JobStep.FAILED,
            100,
            "An unexpected server error occurred.",
            error=str(exc),
        )


@app.exception_handler(Exception)
async def unhandled_exception_handler(_request: Request, exc: Exception) -> JSONResponse:
    """Ensure unhandled exceptions return clean JSON instead of plain-text 500s."""
    logger.exception("Unhandled exception: %s", exc)
    return JSONResponse(
        status_code=500,
        content={"detail": "An unexpected internal server error occurred."},
    )


@app.get("/")
async def health_check() -> dict[str, str]:
    """Health check endpoint for Render and client connectivity checks."""
    return {
        "status": "ok",
        "service": "yt-transcriber-api",
        "version": "1.0.0",
    }


@app.post("/transcribe", response_model=TranscribeResponse)
async def transcribe_video(req: TranscribeRequest) -> TranscribeResponse:
    """Run the full transcription pipeline and return the result directly."""
    job_id = uuid.uuid4().hex
    try:
        return await asyncio.to_thread(_run_pipeline_sync, job_id, req, False)
    except AudioExtractionError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except TranscriptionError as exc:
        raise HTTPException(status_code=502, detail=str(exc)) from exc
    except ExportError as exc:
        raise HTTPException(status_code=500, detail=str(exc)) from exc


@app.post("/transcribe/async", response_model=JobStatusResponse)
async def transcribe_video_async(
    req: TranscribeRequest,
    background_tasks: BackgroundTasks,
) -> JobStatusResponse:
    """Queue a transcription job and return a job_id for polling GET /status/{job_id}."""
    job_id = uuid.uuid4().hex
    _update_job(job_id, JobStep.QUEUED, 5, "Starting transcription job...")
    background_tasks.add_task(_run_async_job, job_id, req)
    return _jobs[job_id]


@app.get("/status/{job_id}", response_model=JobStatusResponse)
async def get_job_status(job_id: str) -> JobStatusResponse:
    """Return live progress and result (when finished) for an async job."""
    job = _jobs.get(job_id)
    if not job:
        raise HTTPException(status_code=404, detail="Transcription job not found.")
    return job


@app.post("/export", response_model=ExportResponse)
async def re_export_transcript(req: ExportRequest) -> ExportResponse:
    """Regenerate DOCX and PDF files after the user edits [?verify] items."""
    job_id = uuid.uuid4().hex
    try:
        docx_file, pdf_file = await asyncio.to_thread(
            generate_exports,
            settings.outputs_dir,
            job_id,
            req.title,
            req.url,
            req.language,
            req.transcript,
            req.export_docx,
            req.export_pdf,
        )
    except ExportError as exc:
        raise HTTPException(status_code=500, detail=str(exc)) from exc

    return ExportResponse(
        job_id=job_id,
        flagged_count=count_flagged_items(req.transcript),
        docx_url=_build_download_url(docx_file),
        pdf_url=_build_download_url(pdf_file),
    )


@app.get("/download/{filename}")
async def download_file(filename: str) -> FileResponse:
    """Safely stream a generated .docx or .pdf file without path traversal."""
    if "/" in filename or "\\" in filename or ".." in filename:
        raise HTTPException(status_code=400, detail="Invalid filename.")

    outputs_root = settings.outputs_dir.resolve()
    target_path = (outputs_root / filename).resolve()

    if not target_path.is_relative_to(outputs_root):
        raise HTTPException(status_code=400, detail="Invalid file path.")

    if not target_path.is_file():
        raise HTTPException(status_code=404, detail="Requested file was not found.")

    suffix = target_path.suffix.lower()
    if suffix == ".docx":
        media_type = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    elif suffix == ".pdf":
        media_type = "application/pdf"
    else:
        raise HTTPException(status_code=400, detail="Unsupported file type.")

    return FileResponse(
        path=target_path,
        media_type=media_type,
        filename=target_path.name,
    )
