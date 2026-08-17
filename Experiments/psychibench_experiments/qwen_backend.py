"""Local Hugging Face backend for Qwen3-4B-Instruct-2507."""

from __future__ import annotations

import os
from pathlib import Path
from typing import Any, Mapping, Sequence

from .schemas import GenerationSettings, ModelSpec


class QwenBackend:
    def __init__(self, spec: ModelSpec, runtime: Mapping[str, Any]):
        try:
            import torch
            from transformers import AutoModelForCausalLM, AutoTokenizer
        except ImportError as error:
            raise RuntimeError(
                "torch and transformers are required; install requirements.txt"
            ) from error

        self._torch = torch
        self.model_id = spec.model_id
        model_path_env = str(spec.options.get("model_path_env", "QWEN_MODEL_PATH"))
        configured_path = os.environ.get(model_path_env, "").strip()
        model_source = configured_path or self.model_id
        if configured_path and not Path(configured_path).expanduser().exists():
            raise FileNotFoundError(f"Qwen model path does not exist: {configured_path}")

        trust_remote_code = bool(spec.options.get("trust_remote_code", True))
        revision = str(spec.options.get("revision", "")).strip() or None
        source_kwargs: dict[str, Any] = {"trust_remote_code": trust_remote_code}
        if not configured_path and revision:
            source_kwargs["revision"] = revision

        use_cuda = torch.cuda.is_available()
        dtype_name = str(
            spec.options.get("dtype_cuda" if use_cuda else "dtype_cpu", "float32")
        )
        dtype = getattr(torch, dtype_name)
        model_kwargs: dict[str, Any] = {
            **source_kwargs,
            "torch_dtype": dtype,
        }
        if use_cuda:
            model_kwargs["device_map"] = spec.options.get("device_map", "auto")

        self._tokenizer = AutoTokenizer.from_pretrained(model_source, **source_kwargs)
        self._model = AutoModelForCausalLM.from_pretrained(model_source, **model_kwargs)
        if not use_cuda:
            self._model = self._model.to("cpu")
        self._model.eval()

        expected_top_p = float(spec.options.get("checkpoint_top_p", 0.8))
        expected_top_k = int(spec.options.get("checkpoint_top_k", 20))
        actual_top_p = float(self._model.generation_config.top_p)
        actual_top_k = int(self._model.generation_config.top_k)
        if actual_top_p != expected_top_p or actual_top_k != expected_top_k:
            raise RuntimeError(
                "Qwen checkpoint generation settings do not match the reported "
                f"configuration: expected top_p={expected_top_p}, top_k={expected_top_k}; "
                f"observed top_p={actual_top_p}, top_k={actual_top_k}"
            )

        self._input_max_tokens = int(spec.options.get("input_max_tokens", 8192))
        self._do_sample = bool(runtime.get("do_sample", True))
        seed = runtime.get("seed")
        if seed is not None:
            torch.manual_seed(int(seed))

    @staticmethod
    def _render_messages(messages: Sequence[Mapping[str, str]]) -> str:
        labels = {"system": "System", "user": "User", "assistant": "Assistant"}
        sections = []
        for message in messages:
            role = str(message.get("role", "user"))
            label = labels.get(role, role.title())
            sections.append(f"{label}: {message.get('content', '')}")
        return "\n\n".join(sections) + "\n\nAssistant: "

    def generate(
        self,
        messages: Sequence[Mapping[str, str]],
        settings: GenerationSettings,
    ) -> str:
        prompt = self._render_messages(messages)
        inputs = self._tokenizer(
            prompt,
            return_tensors="pt",
            truncation=True,
            max_length=self._input_max_tokens,
        )
        input_device = next(self._model.parameters()).device
        inputs = {key: value.to(input_device) for key, value in inputs.items()}
        generation_kwargs = {
            "max_new_tokens": settings.max_output_tokens,
            "temperature": settings.temperature,
            "do_sample": self._do_sample and settings.temperature > 0,
            "pad_token_id": self._tokenizer.eos_token_id,
            "eos_token_id": self._tokenizer.eos_token_id,
        }
        # top_p and top_k are intentionally omitted so that the verified values
        # from the pinned checkpoint generation configuration remain effective.
        with self._torch.no_grad():
            output = self._model.generate(**inputs, **generation_kwargs)
        input_length = inputs["input_ids"].shape[1]
        text = self._tokenizer.decode(output[0][input_length:], skip_special_tokens=True)
        if not text.strip():
            raise RuntimeError("Qwen returned an empty response")
        return text.strip()
