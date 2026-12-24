"""Multilingual DOCX and PDF transcript exporters."""

from datetime import datetime, timezone
import html
import logging
from pathlib import Path
import re
from typing import Optional
import unicodedata

from docx import Document
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Inches, Pt, RGBColor
from weasyprint import HTML

logger = logging.getLogger(__name__)

TIMESTAMP_LINE_RE = re.compile(r"^(\[\d{2}:\d{2}(?::\d{2})?\])\s*(.*)$")
VERIFY_TAG_RE = re.compile(r"\[\?verify\]")


class ExportError(Exception):
    """Raised when generating DOCX or PDF output fails."""


def _safe_filename_stem(title: str, job_id: str) -> str:
    """Build a safe ASCII filename stem from the video title and job ID."""
    ascii_title = (
        unicodedata.normalize("NFKD", title)
        .encode("ascii", "ignore")
        .decode("ascii")
    )
    cleaned = re.sub(r"[^A-Za-z0-9]+", "_", ascii_title).strip("_")
    if not cleaned:
        cleaned = "transcript"
    return f"{cleaned[:48]}_{job_id[:8]}"


def _is_rtl_text(text: str) -> bool:
    """Return True if the first strong directional character in text is RTL."""
    for ch in text:
        bidi = unicodedata.bidirectional(ch)
        if bidi in ("R", "AL"):
            return True
        if bidi == "L":
            return False
    return False


def _set_run_font(run, font_name: str = "Noto Sans") -> None:
    """Set Noto Sans across ASCII, complex-script (CS), and East Asian font slots."""
    run.font.name = font_name
    r_pr = run._r.get_or_add_rPr()
    r_fonts = r_pr.find(qn("w:rFonts"))
    if r_fonts is None:
        r_fonts = OxmlElement("w:rFonts")
        r_pr.insert(0, r_fonts)
    for attr in ("w:ascii", "w:hAnsi", "w:cs", "w:eastAsia"):
        r_fonts.set(qn(attr), font_name)


def _set_paragraph_bidi(paragraph) -> None:
    """Enable RTL paragraph direction in Word XML when needed."""
    p_pr = paragraph._p.get_or_add_pPr()
    if p_pr.find(qn("w:bidi")) is None:
        p_pr.append(OxmlElement("w:bidi"))


def _add_bottom_border(paragraph) -> None:
    """Add a subtle horizontal divider beneath a DOCX paragraph."""
    p_pr = paragraph._p.get_or_add_pPr()
    p_bdr = OxmlElement("w:pBdr")
    bottom = OxmlElement("w:bottom")
    bottom.set(qn("w:val"), "single")
    bottom.set(qn("w:sz"), "6")
    bottom.set(qn("w:space"), "6")
    bottom.set(qn("w:color"), "CBD5E1")
    p_bdr.append(bottom)
    p_pr.append(p_bdr)


def export_docx(
    output_path: Path,
    title: str,
    url: str,
    language: str,
    transcript: str,
) -> Path:
    """Generate a clean, Unicode-safe .docx file with Noto Sans styling."""
    try:
        doc = Document()

        for section in doc.sections:
            section.top_margin = Inches(0.8)
            section.bottom_margin = Inches(0.8)
            section.left_margin = Inches(0.85)
            section.right_margin = Inches(0.85)

        normal_style = doc.styles["Normal"]
        normal_style.font.name = "Noto Sans"
        normal_style.font.size = Pt(11)

        # Title
        title_p = doc.add_paragraph()
        title_p.paragraph_format.space_after = Pt(6)
        if _is_rtl_text(title):
            _set_paragraph_bidi(title_p)
        title_run = title_p.add_run(title)
        title_run.bold = True
        title_run.font.size = Pt(18)
        title_run.font.color.rgb = RGBColor(15, 23, 42)
        _set_run_font(title_run)

        # Metadata header
        meta_p = doc.add_paragraph()
        meta_p.paragraph_format.space_after = Pt(10)
        generated_at = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
        meta_lines = []
        if url:
            meta_lines.append(f"Source: {url}")
        meta_lines.append(f"Language: {language}   |   Generated: {generated_at}")
        meta_run = meta_p.add_run("\n".join(meta_lines))
        meta_run.font.size = Pt(9.5)
        meta_run.font.color.rgb = RGBColor(71, 85, 105)
        _set_run_font(meta_run)
        _add_bottom_border(meta_p)

        # Transcript body
        for raw_line in transcript.splitlines():
            line = raw_line.strip()
            if not line:
                continue

            p = doc.add_paragraph()
            p.paragraph_format.space_before = Pt(3)
            p.paragraph_format.space_after = Pt(5)
            p.paragraph_format.line_spacing = 1.35

            match = TIMESTAMP_LINE_RE.match(line)
            if match:
                ts, body = match.group(1), match.group(2)
                if _is_rtl_text(body):
                    _set_paragraph_bidi(p)

                ts_run = p.add_run(f"{ts} ")
                ts_run.bold = True
                ts_run.font.size = Pt(9.5)
                ts_run.font.color.rgb = RGBColor(37, 99, 235)
                _set_run_font(ts_run)

                body_run = p.add_run(body)
                body_run.font.size = Pt(11)
                body_run.font.color.rgb = RGBColor(30, 41, 59)
                _set_run_font(body_run)
            else:
                if _is_rtl_text(line):
                    _set_paragraph_bidi(p)
                body_run = p.add_run(line)
                body_run.font.size = Pt(11)
                body_run.font.color.rgb = RGBColor(30, 41, 59)
                _set_run_font(body_run)

        doc.save(str(output_path))
        return output_path
    except Exception as exc:
        raise ExportError(f"Failed to generate DOCX file: {exc}") from exc


def _format_pdf_line_html(raw_line: str) -> str:
    """Format a single transcript line into bidirectional-safe HTML."""
    line = raw_line.strip()
    if not line:
        return ""

    match = TIMESTAMP_LINE_RE.match(line)
    if match:
        ts_esc = html.escape(match.group(1))
        body_esc = html.escape(match.group(2))
        body_esc = VERIFY_TAG_RE.sub('<span class="verify-tag">[?verify]</span>', body_esc)
        return (
            '<div class="segment">'
            f'<span class="ts" dir="ltr">{ts_esc}</span>'
            f'<p class="line" dir="auto">{body_esc}</p>'
            "</div>"
        )

    line_esc = html.escape(line)
    line_esc = VERIFY_TAG_RE.sub('<span class="verify-tag">[?verify]</span>', line_esc)
    return f'<p class="line solo" dir="auto">{line_esc}</p>'


def export_pdf(
    output_path: Path,
    title: str,
    url: str,
    language: str,
    transcript: str,
) -> Path:
    """Generate a clean multilingual PDF using WeasyPrint and Noto fonts."""
    try:
        generated_at = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
        title_esc = html.escape(title)
        url_esc = html.escape(url)
        lang_esc = html.escape(language)

        segments_html = "\n".join(
            part for part in (_format_pdf_line_html(ln) for ln in transcript.splitlines()) if part
        )

        url_block = (
            f'<div class="meta-row"><strong>Source:</strong> '
            f'<a href="{url_esc}">{url_esc}</a></div>'
            if url
            else ""
        )

        html_doc = f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <style>
    @page {{
      size: A4;
      margin: 20mm 18mm 22mm 18mm;
      @bottom-center {{
        content: "Page " counter(page) " of " counter(pages);
        font-family: "Noto Sans", sans-serif;
        font-size: 9pt;
        color: #64748b;
      }}
    }}

    body {{
      font-family: "Noto Sans", "Noto Sans Bengali", "Noto Sans Arabic",
                   "Noto Sans Devanagari", "Noto Sans CJK SC",
                   "Noto Sans JP", "Noto Sans KR", sans-serif;
      color: #1e293b;
      font-size: 11pt;
      line-height: 1.6;
      margin: 0;
      padding: 0;
    }}

    .header {{
      border-bottom: 2px solid #e2e8f0;
      padding-bottom: 12px;
      margin-bottom: 18px;
    }}

    h1 {{
      font-size: 17pt;
      line-height: 1.35;
      color: #0f172a;
      margin: 0 0 8px 0;
      unicode-bidi: plaintext;
    }}

    .meta {{
      font-size: 9pt;
      color: #475569;
      line-height: 1.5;
    }}

    .meta-row {{
      margin-bottom: 2px;
      word-break: break-all;
    }}

    .meta a {{
      color: #2563eb;
      text-decoration: none;
    }}

    .segment {{
      margin-bottom: 10px;
      page-break-inside: avoid;
    }}

    .ts {{
      display: inline-block;
      font-size: 8.5pt;
      font-weight: 700;
      color: #1d4ed8;
      background-color: #eff6ff;
      border-radius: 4px;
      padding: 1px 6px;
      margin-bottom: 2px;
    }}

    .line {{
      margin: 2px 0 0 0;
      unicode-bidi: plaintext;
      text-align: start;
    }}

    .solo {{
      margin-bottom: 10px;
    }}

    .verify-tag {{
      background-color: #fef3c7;
      color: #92400e;
      font-weight: 700;
      font-size: 8.5pt;
      padding: 0 4px;
      border-radius: 3px;
    }}
  </style>
</head>
<body>
  <div class="header">
    <h1 dir="auto">{title_esc}</h1>
    <div class="meta">
      {url_block}
      <div class="meta-row">
        <strong>Language:</strong> {lang_esc} &nbsp;|&nbsp;
        <strong>Generated:</strong> {generated_at}
      </div>
    </div>
  </div>
  <main>
    {segments_html}
  </main>
</body>
</html>"""

        HTML(string=html_doc).write_pdf(str(output_path))
        return output_path
    except Exception as exc:
        raise ExportError(f"Failed to generate PDF file: {exc}") from exc


def generate_exports(
    outputs_dir: Path,
    job_id: str,
    title: str,
    url: str,
    language: str,
    transcript: str,
    want_docx: bool,
    want_pdf: bool,
) -> tuple[Optional[str], Optional[str]]:
    """Generate requested DOCX/PDF files and return their filenames."""
    outputs_dir.mkdir(parents=True, exist_ok=True)
    stem = _safe_filename_stem(title, job_id)

    docx_filename: Optional[str] = None
    pdf_filename: Optional[str] = None

    if want_docx:
        docx_filename = f"{stem}.docx"
        export_docx(outputs_dir / docx_filename, title, url, language, transcript)

    if want_pdf:
        pdf_filename = f"{stem}.pdf"
        export_pdf(outputs_dir / pdf_filename, title, url, language, transcript)

    return docx_filename, pdf_filename
