"""Resolve and extract the local attachments used by the matched-pair benchmark."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Any, Sequence


IMAGE_SUFFIXES = {".jpg", ".jpeg", ".png", ".bmp", ".tif", ".tiff"}
AUDIO_SUFFIXES = {".mp3", ".wav", ".m4a", ".aac"}


@dataclass(frozen=True)
class AttachmentExtraction:
    content: str
    tools_used: tuple[str, ...]
    errors: tuple[str, ...]


def find_attachment_files(
    attachments_dir: str | Path,
    *,
    language_directory: str,
    attachment_index: int | str,
) -> list[Path]:
    """Return every non-hidden file whose stem equals the language-level No."""

    language_root = Path(attachments_dir) / language_directory
    if not language_root.is_dir():
        raise FileNotFoundError(f"Attachment language directory does not exist: {language_root}")
    matches = sorted(
        (
            path
            for path in language_root.glob(f"{attachment_index}.*")
            if path.is_file() and not path.name.startswith(".")
        ),
        key=lambda path: (path.suffix.lower(), path.name),
    )
    if not matches:
        raise FileNotFoundError(
            f"No attachment found for {language_directory}/{attachment_index}.*"
        )
    return matches


class AttachmentReader:
    """Convert images, PDFs and audio to the text consumed by the original agents."""

    def __init__(self, *, max_characters: int = 2000):
        self.max_characters = max(1, int(max_characters))
        self._ocr_reader: Any | None = None
        self._ocr_initialization_attempted = False
        self._whisper_model: Any | None = None

    def read_many(self, paths: Sequence[Path]) -> AttachmentExtraction:
        contents: list[str] = []
        tools: list[str] = []
        errors: list[str] = []
        for path in paths:
            result = self.read(path)
            if result.content.strip():
                if len(paths) == 1:
                    contents.append(result.content.strip())
                else:
                    contents.append(f"[Attachment: {path.name}]\n{result.content.strip()}")
            tools.extend(result.tools_used)
            errors.extend(result.errors)
        content = "\n\n".join(contents)[: self.max_characters]
        return AttachmentExtraction(
            content=content,
            tools_used=tuple(dict.fromkeys(tools)),
            errors=tuple(errors),
        )

    def read(self, path: str | Path) -> AttachmentExtraction:
        resolved = Path(path)
        if not resolved.is_file():
            return AttachmentExtraction("", (), (f"File does not exist: {resolved}",))
        suffix = resolved.suffix.lower()
        if suffix == ".pdf":
            return self._read_pdf(resolved)
        if suffix in IMAGE_SUFFIXES:
            return self._read_image(resolved)
        if suffix in AUDIO_SUFFIXES:
            return self._read_audio(resolved)
        if suffix in {".txt", ".md", ".csv"}:
            return self._read_text(resolved)
        return AttachmentExtraction(
            "",
            (),
            (f"Unsupported attachment type: {resolved.suffix}",),
        )

    def _read_pdf(self, path: Path) -> AttachmentExtraction:
        errors: list[str] = []
        try:
            import pdfplumber

            with pdfplumber.open(path) as document:
                text = "\n".join(
                    page_text
                    for page in document.pages
                    if (page_text := page.extract_text())
                )
            if text.strip():
                return AttachmentExtraction(text[: self.max_characters], ("pdfplumber",), ())
        except Exception as error:
            errors.append(f"pdfplumber: {type(error).__name__}: {error}")

        try:
            from pypdf import PdfReader

            document = PdfReader(str(path))
            text = "\n".join(page.extract_text() or "" for page in document.pages)
            if text.strip():
                return AttachmentExtraction(text[: self.max_characters], ("pypdf",), tuple(errors))
            errors.append("pypdf: no extractable text")
        except Exception as error:
            errors.append(f"pypdf: {type(error).__name__}: {error}")
        return AttachmentExtraction("", (), tuple(errors))

    def _initialize_easyocr(self) -> Any | None:
        if self._ocr_initialization_attempted:
            return self._ocr_reader
        self._ocr_initialization_attempted = True
        try:
            import easyocr

            self._ocr_reader = easyocr.Reader(["ch_sim", "en"])
        except Exception:
            self._ocr_reader = None
        return self._ocr_reader

    def _read_image(self, path: Path) -> AttachmentExtraction:
        errors: list[str] = []
        reader = self._initialize_easyocr()
        if reader is not None:
            try:
                detections = reader.readtext(str(path))
                text = "\n".join(
                    str(detection[1])
                    for detection in detections
                    if len(detection) >= 3 and float(detection[2]) > 0.5
                )
                if text.strip():
                    return AttachmentExtraction(text[: self.max_characters], ("EasyOCR",), ())
                errors.append("EasyOCR: no text detected above confidence 0.5")
            except Exception as error:
                errors.append(f"EasyOCR: {type(error).__name__}: {error}")
        else:
            errors.append("EasyOCR: unavailable or initialization failed")

        try:
            import pytesseract
            from PIL import Image

            text = pytesseract.image_to_string(Image.open(path), lang="chi_sim+eng")
            if text.strip():
                return AttachmentExtraction(
                    text[: self.max_characters], ("Tesseract",), tuple(errors)
                )
            errors.append("Tesseract: no text detected")
        except Exception as error:
            errors.append(f"Tesseract: {type(error).__name__}: {error}")
        return AttachmentExtraction("", (), tuple(errors))

    def _read_audio(self, path: Path) -> AttachmentExtraction:
        try:
            if self._whisper_model is None:
                import whisper

                self._whisper_model = whisper.load_model("base")
            result = self._whisper_model.transcribe(str(path))
            text = str(result.get("text", "")).strip()
            if text:
                return AttachmentExtraction(
                    text[: self.max_characters], ("OpenAI Whisper (base)",), ()
                )
            return AttachmentExtraction("", (), ("OpenAI Whisper: empty transcription",))
        except Exception as error:
            return AttachmentExtraction(
                "",
                (),
                (f"OpenAI Whisper: {type(error).__name__}: {error}",),
            )

    def _read_text(self, path: Path) -> AttachmentExtraction:
        errors: list[str] = []
        for encoding in ("utf-8", "gbk"):
            try:
                text = path.read_text(encoding=encoding)
                return AttachmentExtraction(
                    text[: self.max_characters], (f"text reader ({encoding})",), tuple(errors)
                )
            except Exception as error:
                errors.append(f"{encoding}: {type(error).__name__}: {error}")
        return AttachmentExtraction("", (), tuple(errors))

