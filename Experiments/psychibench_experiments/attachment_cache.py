"""Load the standardized attachment text used in the released experiments."""

from __future__ import annotations

from dataclasses import dataclass
import json
from pathlib import Path
from typing import Any, Mapping, Sequence


LANGUAGE_ALIASES = {
    "zh": "zh",
    "cn": "zh",
    "chinese": "zh",
    "en": "en",
    "english": "en",
}


def normalize_language(value: str) -> str:
    normalized = LANGUAGE_ALIASES.get(str(value).strip().lower())
    if normalized is None:
        raise ValueError(f"Unsupported language: {value!r}")
    return normalized


@dataclass(frozen=True)
class CachedAttachment:
    language: str
    attachment_index: int
    attachment_path: str
    attachment: str


class AttachmentTextCache:
    """Map ``(language, attachment_index)`` to the archived input text."""

    def __init__(self, records: Sequence[Mapping[str, Any]]):
        entries: dict[tuple[str, int], CachedAttachment] = {}
        for record in records:
            language = normalize_language(str(record.get("language", "")))
            try:
                attachment_index = int(record["attachment_index"])
            except (KeyError, TypeError, ValueError) as error:
                raise ValueError("Attachment-cache record has an invalid attachment_index") from error
            attachment_path = str(record.get("attachment_path", "")).strip()
            attachment = str(record.get("attachment", "")).strip()
            if not attachment_path:
                raise ValueError(f"Attachment {language}/{attachment_index} has no path")
            if not attachment:
                raise ValueError(f"Attachment {language}/{attachment_index} has no standardized text")
            key = (language, attachment_index)
            if key in entries:
                raise ValueError(f"Duplicate attachment-cache key: {key}")
            entries[key] = CachedAttachment(
                language=language,
                attachment_index=attachment_index,
                attachment_path=attachment_path,
                attachment=attachment,
            )
        self._entries = entries

    @classmethod
    def from_jsonl(cls, path: str | Path) -> "AttachmentTextCache":
        resolved = Path(path)
        if not resolved.is_file():
            raise FileNotFoundError(f"Attachment-text cache does not exist: {resolved}")
        records = []
        with resolved.open("r", encoding="utf-8") as handle:
            for line_number, line in enumerate(handle, 1):
                if not line.strip():
                    continue
                try:
                    value = json.loads(line)
                except json.JSONDecodeError as error:
                    raise ValueError(
                        f"Invalid JSONL in {resolved} at line {line_number}: {error}"
                    ) from error
                if not isinstance(value, Mapping):
                    raise ValueError(
                        f"Attachment cache line {line_number} is not a JSON object"
                    )
                records.append(value)
        return cls(records)

    def resolve(self, language: str, attachment_index: int | str) -> CachedAttachment:
        key = (normalize_language(language), int(attachment_index))
        try:
            return self._entries[key]
        except KeyError as error:
            raise KeyError(f"Attachment-text cache has no entry for {key[0]}/{key[1]}") from error

    def validate_release_inventory(self) -> None:
        """Require the 60 Chinese and 60 English standardized attachments."""

        expected = {
            (language, attachment_index)
            for language in ("zh", "en")
            for attachment_index in range(1, 61)
        }
        observed = set(self._entries)
        if observed != expected:
            missing = sorted(expected - observed)
            unexpected = sorted(observed - expected)
            raise ValueError(
                "Attachment-text cache must contain indices 1--60 for both "
                f"languages; missing={missing}, unexpected={unexpected}"
            )

    def __len__(self) -> int:
        return len(self._entries)
