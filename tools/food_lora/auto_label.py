#!/usr/bin/env python3
"""Auto-label food photos with a strong OpenAI-compatible VLM (silver labels).

The script sends each photo to a teacher VLM (for example Qwen4-Max on
DashScope, Gemini, Doubao or a local vLLM server) using the *same* system
prompt the app uses for photo recognition, asks for ``--samples`` independent
answers, and aggregates them into rows that ``build_vision_dataset.py`` can
consume directly:

* dish names are alias-normalised and voted (3 samples -> 2 votes, 5 -> 3);
* grams / calories take the median, and P25-P75 plus the teacher's own range
  are written to ``grams_min/max`` / ``calories_min/max``;
* bboxes are clustered by IoU and reduced to a median box;
* when a dish matches ``assets/seed_foods.json`` the nutrition is recomputed
  from the per-100g values x grams instead of trusting the teacher's numbers;
* every row is validated with ``build_vision_dataset.build_dish`` and rows
  that fail are dropped into the review queue.

Outputs in ``--out-dir``:

* ``vision_labels.auto.csv``  -- aggregated labels (same columns as the
  template plus the four range columns), ready for the training builder;
* ``review_queue.csv``        -- images with any flag, with a ``flags`` column
  (codes documented in ``tools/food_lora/README.md``) and human-readable
  ``details``;
* ``raw/<hash>_<run>.json``   -- every raw teacher answer, for audit/resume;
* ``auto_label_report.json``  -- counts and flag histogram.

The teacher output is a *silver label*: spot-check it before training. This
script never writes any API key to disk; the key is read from the environment
variable named by ``--api-key-env`` (default ``FOOD_LABEL_API_KEY``). Leave the
variable unset for local servers that do not need authentication.

Examples::

    # Aliyun Bailian (Qwen4-Max), key in FOOD_LABEL_API_KEY
    python tools/food_lora/auto_label.py \\
        --images-dir data/vision_images --out-dir build/food_lora_auto \\
        --base-url https://dashscope.aliyuncs.com/compatible-mode/v1 \\
        --model qwen4-max --samples 3 --resume

    # Local vLLM (no key), pilot on 20 images
    python tools/food_lora/auto_label.py \\
        --images-dir data/vision_images --out-dir build/food_lora_auto \\
        --base-url http://127.0.0.1:8000/v1 --model qwen --samples 1 --limit 20

Only the Python standard library is used.
"""

from __future__ import annotations

import argparse
import base64
import concurrent.futures
import csv
import hashlib
import json
import math
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))

import build_dataset as bd  # noqa: E402
import build_vision_dataset as bvd  # noqa: E402
import eval_utils as eu  # noqa: E402

PHOTO_USER_TEXT = bvd.PHOTO_USER_TEXT

IMAGE_MIME_TYPES = {
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".png": "image/png",
    ".webp": "image/webp",
    ".bmp": "image/bmp",
}

DEFAULT_ASSUMPTION = "按照片估算"
NUMERIC_DISAGREEMENT_KCAL = 0.30
NUMERIC_DISAGREEMENT_GRAMS = 0.35
SEED_KCAL_MISMATCH_RATIO = 0.30
ATWATER_MISMATCH_RATIO = 0.15
ROUND_NUMBER_MIN_RATIO = 0.8
ROUND_NUMBER_STEP = 50.0
BBOX_IOU_THRESHOLD = 0.5

# Same columns as vision_labels.example.csv, with the four range columns
# appended (all of which build_vision_dataset.py already understands).
CSV_COLUMNS = (
    "image",
    "dish_name",
    "category",
    "grams",
    "calories",
    "protein_g",
    "fat_g",
    "carbs_g",
    "sodium_mg",
    "portion_label",
    "units",
    "bbox",
    "confidence",
    "assumptions",
    "note",
    "image_quality",
    "grams_min",
    "grams_max",
    "calories_min",
    "calories_max",
)

REVIEW_COLUMNS = (
    "image",
    "flags",
    "details",
    "successful_runs",
    "total_runs",
    "dish_count",
    "dishes",
    "image_quality",
    "note",
)

# Obvious synonyms that users type. Every target must exist in seed_foods.json
# (aliases without a matching seed food are ignored). Users can add more with
# ``--aliases aliases.json`` (a JSON object: {"别名": "规范菜名"}).
BUILTIN_ALIASES = {
    "西红柿炒蛋": "番茄炒蛋",
    "西红柿炒鸡蛋": "番茄炒蛋",
    "番茄炒鸡蛋": "番茄炒蛋",
    "宫爆鸡丁": "宫保鸡丁",
    "鱼香肉丝盖浇饭": "鱼香肉丝盖饭",
    "黄焖鸡饭": "黄焖鸡米饭",
}

ANNOTATION_RULES = """标注补充要求（只影响估算，输出仍必须是上面的 JSON 契约，不要输出任何额外文字）：
- 先辨认容器/件数/参照物，再估份量：grams 尽量按「件数 × 单件克数」；给出 grams_range；不要一律凑成 250g、500kcal 这类整数。
- calories 要与宏量大致自洽（约 4*protein_g + 9*fat_g + 4*carbs_g）；没有把握时给更宽的 calories_range，并在 assumptions 写明依据。
- 餐馆或外卖做法按用油较多、份量较大估算，并在 assumptions 写明（如「按餐馆做法估算」）；家常做法也请注明。
- bbox 使用 0-1 归一化坐标 [x, y, 宽, 高]；菜品明显分开时才标，看不清就省略。
- 非食物照片返回 {"dishes":[],"note":"未识别到食物"}。"""


class LabelApiError(RuntimeError):
    """Raised when a teacher API call or its JSON payload fails."""


DEFAULT_USER_AGENT = "qingka-food-labeler/1.0"


@dataclass(frozen=True)
class TeacherConfig:
    base_url: str
    model: str
    api_key: str = ""
    timeout: float = 120.0
    max_tokens: int = 1200
    response_format: str = "json_object"
    extra_body: dict[str, Any] | None = None
    retries: int = 2
    user_agent: str = DEFAULT_USER_AGENT
    extra_headers: dict[str, str] | None = None


@dataclass(frozen=True)
class LabelOptions:
    nutrition_backfill: bool = True
    min_confidence: float = 0.6
    bbox_format: str = "auto"


# ---------------------------------------------------------------------------
# Small pure helpers
# ---------------------------------------------------------------------------


def normalize_base_url(raw: str) -> str:
    """Mirror ``normalizeAiBaseUrl`` in ``ai_service.dart``."""

    trimmed = (raw or "").strip()
    if not trimmed:
        return ""
    without_trailing = re.sub(r"/+$", "", trimmed)
    parts = urllib.parse.urlsplit(without_trailing)
    if not parts.scheme or not parts.netloc:
        return trimmed
    path = parts.path.rstrip("/")
    while path.endswith("/v1") and len(path) > 3 and path[:-3].endswith("/v1"):
        path = path[:-3]
    if not path.endswith("/v1"):
        path = f"{path}/v1"
    return f"{parts.scheme}://{parts.netloc}{path}"


def _norm_name(name: Any) -> str:
    return re.sub(r"\s+", "", str(name or "")).lower()


def _as_float(value: Any) -> float | None:
    if isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        number = float(value)
    elif isinstance(value, str):
        try:
            number = float(value.strip())
        except ValueError:
            return None
    else:
        return None
    return number if math.isfinite(number) else None


def percentile(values: Sequence[float], q: float) -> float:
    """Linear-interpolated percentile (same as numpy's default)."""

    ordered = sorted(float(v) for v in values)
    if not ordered:
        raise ValueError("percentile 需要至少一个值")
    if len(ordered) == 1:
        return ordered[0]
    rank = max(0.0, min(1.0, q)) * (len(ordered) - 1)
    low = int(math.floor(rank))
    high = int(math.ceil(rank))
    if low == high:
        return ordered[low]
    fraction = rank - low
    return ordered[low] * (1 - fraction) + ordered[high] * fraction


def _median(values: Sequence[float]) -> float:
    return percentile(values, 0.5)


def _most_common_text(values: Sequence[Any]) -> str:
    counts = Counter(
        value.strip() for value in values if isinstance(value, str) and value.strip()
    )
    if not counts:
        return ""
    return sorted(counts.items(), key=lambda item: (-item[1], item[0]))[0][0]


def _parse_range(raw: Any, lower: float, upper: float) -> list[float] | None:
    if not isinstance(raw, (list, tuple)) or len(raw) < 2:
        return None
    low = _as_float(raw[0])
    high = _as_float(raw[1])
    if low is None or high is None:
        return None
    if not (lower <= low <= high <= upper):
        return None
    return [low, high]


def _clean_assumptions(raw: Any) -> list[str]:
    if isinstance(raw, str):
        items = [raw]
    elif isinstance(raw, (list, tuple)):
        items = [item for item in raw if isinstance(item, (str, int, float))]
    else:
        return []
    cleaned: list[str] = []
    for item in items:
        text = str(item).replace("|", "/").replace("\n", " ").strip()
        if text and text not in cleaned:
            cleaned.append(text)
        if len(cleaned) >= 6:
            break
    return cleaned


def _serialize_units(raw_units: Any) -> str:
    """Serialize units like ``vision_labels.example.csv`` (``个=35;份=200``)."""

    if not isinstance(raw_units, list):
        return ""
    parts: list[str] = []
    seen: set[str] = set()
    for entry in raw_units:
        if not isinstance(entry, dict):
            continue
        label = str(entry.get("label") or "").strip()
        grams = _as_float(entry.get("grams"))
        if not label or label in seen or grams is None or not (0.1 <= grams <= 3000):
            continue
        if any(mark in label for mark in ";=|"):
            continue
        seen.add(label)
        parts.append(f"{label}={bd.number(grams, 2)}")
        if len(parts) >= 6:
            break
    if not parts:
        return ""
    text = ";".join(parts)
    try:
        bvd.parse_units(text)
    except bd.DatasetError:
        return ""
    return text


def _clean_bbox(x: float, y: float, w: float, h: float) -> list[float] | None:
    if not all(math.isfinite(value) for value in (x, y, w, h)):
        return None
    if x < -0.001 or y < -0.001 or x >= 1.0 or y >= 1.0 or w <= 0 or h <= 0:
        return None
    x = min(max(x, 0.0), 0.99)
    y = min(max(y, 0.0), 0.99)
    w = min(w, 1.0 - x)
    h = min(h, 1.0 - y)
    if w < 0.02 or h < 0.02:
        return None
    x = round(x, 4)
    y = round(y, 4)
    w = round(w, 4)
    h = round(h, 4)
    if x + w > 1.0:
        w = round(1.0 - x, 4)
    if y + h > 1.0:
        h = round(1.0 - y, 4)
    if w < 0.02 or h < 0.02:
        return None
    return [x, y, w, h]


def normalize_bbox(raw: Any, bbox_format: str = "auto") -> list[float] | None:
    """Normalize a teacher bbox to 0-1 ``[x, y, w, h]``.

    ``auto`` treats values <= 1 as ``[x, y, w, h]`` first (the contract in the
    prompt) and values in a 0-1000 scale as ``[x1, y1, x2, y2]`` first (the
    convention some Qwen models use), falling back to the other layout.
    """

    if bbox_format not in ("auto", "xywh", "xyxy"):
        raise ValueError(f"未知 bbox_format: {bbox_format!r}")
    if not isinstance(raw, (list, tuple)) or len(raw) < 4:
        return None
    values = [_as_float(value) for value in raw[:4]]
    if any(value is None for value in values):
        return None
    x, y, third, fourth = (float(value) for value in values if value is not None)
    scaled = False
    largest = max(x, y, third, fourth)
    if largest > 1.0001:
        if largest > 1000.0001:
            return None
        x, y, third, fourth = x / 1000.0, y / 1000.0, third / 1000.0, fourth / 1000.0
        scaled = True
    if bbox_format == "auto":
        modes = ["xyxy", "xywh"] if scaled else ["xywh", "xyxy"]
    else:
        modes = [bbox_format]
    for mode in modes:
        if mode == "xywh":
            box = _clean_bbox(x, y, third, fourth)
        else:
            box = _clean_bbox(x, y, third - x, fourth - y)
        if box is not None:
            return box
    return None


def bbox_iou(a: Sequence[float], b: Sequence[float]) -> float:
    ax, ay, aw, ah = a
    bx, by, bw, bh = b
    left = max(ax, bx)
    top = max(ay, by)
    right = min(ax + aw, bx + bw)
    bottom = min(ay + ah, by + bh)
    intersection = max(0.0, right - left) * max(0.0, bottom - top)
    union = aw * ah + bw * bh - intersection
    return intersection / union if union > 0 else 0.0


def _aggregate_range(
    points: Sequence[float],
    low_hints: Sequence[float],
    high_hints: Sequence[float],
    point: float,
    lower: float,
    upper: float,
) -> tuple[float, float]:
    ordered = [float(value) for value in points]
    if len(ordered) >= 2:
        low = percentile(ordered, 0.25)
        high = percentile(ordered, 0.75)
    else:
        low = high = float(point)
    if low_hints and high_hints:
        low = min(low, _median(low_hints))
        high = max(high, _median(high_hints))
    low = max(lower, min(low, float(point)))
    high = min(upper, max(high, float(point)))
    if high < low:
        low = high = float(point)
    return low, high


def _finalize_range(
    point: float,
    low: float,
    high: float,
    lower: float,
    upper: float,
    digits: int,
) -> tuple[float | None, float | None]:
    point_r = round(float(point), digits)
    low_r = max(lower, min(round(float(low), digits), point_r))
    high_r = min(upper, max(round(float(high), digits), point_r))
    if low_r > high_r:
        low_r = high_r = point_r
    if high_r - low_r < 1e-9:
        return None, None
    return low_r, high_r


# ---------------------------------------------------------------------------
# Seed foods, aliases and prompts
# ---------------------------------------------------------------------------


def read_aliases(path: Path | None) -> dict[str, str]:
    if path is None:
        return {}
    if not path.is_file():
        raise ValueError(f"找不到别名文件: {path}")
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise ValueError(f"别名文件不是合法 JSON: {path}: {exc}") from exc
    if not isinstance(raw, dict):
        raise ValueError("--aliases 应为 JSON 对象：{\"别名\": \"规范菜名\"}")
    aliases: dict[str, str] = {}
    for alias, canonical in raw.items():
        alias_text = str(alias or "").strip()
        canonical_text = str(canonical or "").strip()
        if alias_text and canonical_text:
            aliases[alias_text] = canonical_text
    return aliases


def build_alias_map(
    foods: Sequence[bd.Food],
    extra_aliases: dict[str, str] | None = None,
) -> tuple[dict[str, str], dict[str, str]]:
    """Return ``(alias_map, hints)``.

    ``alias_map`` maps ``_norm_name(raw)`` to either a seed food's canonical
    name or a user supplied canonical target. ``hints`` only holds aliases
    whose target is a seed food (used in the teacher prompt).
    """

    seed_names = {food.name for food in foods}
    alias_map = {_norm_name(name): name for name in seed_names}
    hints: dict[str, str] = {}
    combined = dict(BUILTIN_ALIASES)
    combined.update(extra_aliases or {})
    for alias, canonical in combined.items():
        alias_text = str(alias or "").strip()
        canonical_text = str(canonical or "").strip()
        if not alias_text or not canonical_text:
            continue
        key = _norm_name(alias_text)
        if key in alias_map:
            continue
        target = alias_map.get(_norm_name(canonical_text))
        if target is None:
            # An unknown canonical target can still normalize name voting, but
            # it does not match a seed food and is not advertised to teachers.
            alias_map[key] = canonical_text
            continue
        alias_map[key] = target
        hints[alias_text] = target
    return alias_map, hints


def build_label_user_text(
    foods: Sequence[bd.Food],
    alias_hints: dict[str, str] | None = None,
    *,
    include_names: bool = True,
) -> str:
    parts = [PHOTO_USER_TEXT, ANNOTATION_RULES.strip()]
    if alias_hints:
        examples = "、".join(
            f"{alias}→{canonical}"
            for alias, canonical in sorted(alias_hints.items())[:20]
        )
        parts.append(f"- 同义菜名请归一到本地食物库规范名，例如：{examples}。")
    if include_names:
        names = "、".join(food.name for food in foods)
        parts.append(f"- 如果菜名与以下规范名同义，请优先使用规范名：{names}")
    return "\n\n".join(parts)


def build_messages(
    data_url: str,
    user_text: str,
    system_prompt: str,
) -> list[dict[str, Any]]:
    return [
        {"role": "system", "content": system_prompt},
        {
            "role": "user",
            "content": [
                {"type": "text", "text": user_text},
                {"type": "image_url", "image_url": {"url": data_url}},
            ],
        },
    ]


def build_payload(
    cfg: TeacherConfig,
    messages: Sequence[dict[str, Any]],
    temperature: float,
) -> dict[str, Any]:
    payload: dict[str, Any] = {
        "model": cfg.model,
        "messages": list(messages),
        "temperature": temperature,
        "max_tokens": cfg.max_tokens,
    }
    if cfg.response_format == "json_object":
        payload["response_format"] = {"type": "json_object"}
    if cfg.extra_body:
        payload.update(cfg.extra_body)
    return payload


# ---------------------------------------------------------------------------
# Teacher API
# ---------------------------------------------------------------------------


def _chat_completion(
    cfg: TeacherConfig,
    messages: Sequence[dict[str, Any]],
    temperature: float,
) -> str:
    """POST one OpenAI-compatible chat completion and return the text content."""

    url = cfg.base_url.rstrip("/") + "/chat/completions"
    payload = build_payload(cfg, messages, temperature)
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    headers = {
        "Content-Type": "application/json",
        "Accept": "application/json",
        "User-Agent": cfg.user_agent or DEFAULT_USER_AGENT,
    }
    for key, value in (cfg.extra_headers or {}).items():
        if str(key).strip() and str(value):
            headers[str(key).strip()] = str(value)
    if cfg.api_key:
        headers["Authorization"] = f"Bearer {cfg.api_key}"
    request = urllib.request.Request(url, data=body, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(request, timeout=cfg.timeout) as response:
            raw = response.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as exc:
        detail = ""
        try:
            detail = exc.read().decode("utf-8", errors="replace")[:500]
        except Exception:  # noqa: BLE001 - best-effort error body
            detail = ""
        try:
            exc.close()
        except Exception:  # noqa: BLE001 - best-effort cleanup
            pass
        raise LabelApiError(f"HTTP {exc.code}: {detail or exc.reason}") from exc
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        raise LabelApiError(f"请求失败: {exc}") from exc
    try:
        data = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise LabelApiError(f"响应不是 JSON: {raw[:200]}") from exc
    if not isinstance(data, dict):
        raise LabelApiError(f"响应不是 JSON 对象: {raw[:200]}")
    if data.get("error"):
        raise LabelApiError(f"服务返回错误: {str(data['error'])[:300]}")
    choices = data.get("choices")
    if not isinstance(choices, list) or not choices or not isinstance(choices[0], dict):
        raise LabelApiError(f"响应缺少 choices: {raw[:200]}")
    message = choices[0].get("message")
    content = message.get("content") if isinstance(message, dict) else None
    if isinstance(content, list):
        content = "".join(
            str(part.get("text") or "")
            for part in content
            if isinstance(part, dict)
        )
    if not isinstance(content, str) or not content.strip():
        raise LabelApiError("模型返回空 content（可能是只返回了思考过程）")
    return content


def _request_once(
    cfg: TeacherConfig,
    data_url: str,
    user_text: str,
    system_prompt: str,
    temperature: float,
) -> tuple[str, dict[str, Any]]:
    messages = build_messages(data_url, user_text, system_prompt)
    content = _chat_completion(cfg, messages, temperature)
    parsed = eu.decode_json_object(content)
    if parsed is None:
        raise LabelApiError("无法从返回内容解析 JSON 对象")
    if not isinstance(parsed.get("dishes"), list):
        raise LabelApiError("返回 JSON 缺少 dishes 数组")
    return content, parsed


def _image_data_url(path: Path) -> str:
    mime = IMAGE_MIME_TYPES.get(path.suffix.lower())
    if mime is None:
        raise OSError(f"不支持的图片格式: {path.suffix}")
    data = path.read_bytes()
    if not data:
        raise OSError("图片文件为空")
    encoded = base64.b64encode(data).decode("ascii")
    return f"data:{mime};base64,{encoded}"


def _cache_path(raw_dir: Path, image_rel: str, run_index: int) -> Path:
    digest = hashlib.sha1(image_rel.encode("utf-8")).hexdigest()[:12]
    return raw_dir / f"{digest}_{run_index}.json"


def _write_json(path: Path, value: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )


def _prompt_sha(system_prompt: str, user_text: str) -> str:
    return hashlib.sha256(
        f"{system_prompt}\n---\n{user_text}".encode("utf-8")
    ).hexdigest()[:16]


def _load_cached(
    path: Path, cfg: TeacherConfig, prompt_sha: str
) -> dict[str, Any] | None:
    if not path.is_file():
        return None
    try:
        record = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    if not isinstance(record, dict):
        return None
    if not record.get("ok"):
        return None
    if record.get("model") != cfg.model or record.get("base_url") != cfg.base_url:
        return None
    if record.get("prompt_sha") != prompt_sha:
        return None
    parsed = record.get("parsed")
    if not isinstance(parsed, dict) or not isinstance(parsed.get("dishes"), list):
        return None
    return record


def _label_single_run(
    cfg: TeacherConfig,
    image_rel: str,
    run_index: int,
    data_url: str,
    user_text: str,
    system_prompt: str,
    temperature: float,
    raw_dir: Path,
    resume: bool,
    retry_delay: float,
) -> dict[str, Any]:
    cache_path = _cache_path(raw_dir, image_rel, run_index)
    prompt_sha = _prompt_sha(system_prompt, user_text)
    if resume:
        cached = _load_cached(cache_path, cfg, prompt_sha)
        if cached is not None:
            return cached
    last_error = "未知错误"
    for attempt in range(max(0, cfg.retries) + 1):
        try:
            content, parsed = _request_once(
                cfg, data_url, user_text, system_prompt, temperature
            )
            record = {
                "image": image_rel,
                "run": run_index,
                "model": cfg.model,
                "base_url": cfg.base_url,
                "prompt_sha": prompt_sha,
                "ok": True,
                "content": content,
                "parsed": parsed,
                "error": "",
            }
            _write_json(cache_path, record)
            return record
        except LabelApiError as exc:
            last_error = str(exc)
            if attempt < cfg.retries and retry_delay > 0:
                time.sleep(min(retry_delay * (2**attempt), 30.0))
    record = {
        "image": image_rel,
        "run": run_index,
        "model": cfg.model,
        "base_url": cfg.base_url,
        "ok": False,
        "content": "",
        "parsed": None,
        "error": last_error,
    }
    _write_json(cache_path, record)
    return record


def _label_image(
    image_rel: str,
    images_dir: Path,
    cfg: TeacherConfig,
    user_text: str,
    system_prompt: str,
    temperature: float,
    samples: int,
    raw_dir: Path,
    resume: bool,
    retry_delay: float,
    image_hint: str = "",
) -> dict[str, Any]:
    image_path = images_dir / image_rel
    try:
        data_url = _image_data_url(image_path)
    except OSError as exc:
        return {
            "image": image_rel,
            "runs": [],
            "total_runs": samples,
            "error": f"读取图片失败: {exc}",
            "errors": [str(exc)],
        }
    runs: list[dict[str, Any]] = []
    errors: list[str] = []
    effective_user_text = user_text
    if image_hint.strip():
        hint = image_hint.strip().replace("」", "")
        effective_user_text = (
            f"{user_text}\n\n- 参考信息：这张图来自图像分类数据集，"
            f"原始分类标签为「{hint}」（可能有错标或只拍到其中一道菜；"
            f"请严格以你看到的画面为准，标签与画面不符时忽略标签）。"
        )
    for run_index in range(samples):
        record = _label_single_run(
            cfg,
            image_rel,
            run_index,
            data_url,
            effective_user_text,
            system_prompt,
            temperature,
            raw_dir,
            resume,
            retry_delay,
        )
        if record.get("ok") and isinstance(record.get("parsed"), dict):
            runs.append(record["parsed"])
        else:
            errors.append(str(record.get("error") or "未知错误"))
    return {
        "image": image_rel,
        "runs": runs,
        "total_runs": samples,
        "error": "",
        "errors": errors,
    }


# ---------------------------------------------------------------------------
# Aggregation
# ---------------------------------------------------------------------------


def extract_observations(
    runs: Sequence[dict[str, Any]],
    alias_map: dict[str, str],
    bbox_format: str = "auto",
) -> list[dict[str, Any]]:
    """Flatten ``dishes`` from successful runs into normalized observations."""

    observations: list[dict[str, Any]] = []
    for run_index, payload in enumerate(runs):
        if not isinstance(payload, dict):
            continue
        dishes = payload.get("dishes")
        if not isinstance(dishes, list):
            continue
        for raw in dishes:
            if not isinstance(raw, dict):
                continue
            raw_name = str(raw.get("name") or "").strip()
            if not raw_name:
                continue
            canonical = alias_map.get(_norm_name(raw_name), raw_name)
            grams = _as_float(raw.get("grams"))
            if grams is not None and not (1.0 <= grams <= 3000.0):
                grams = None
            calories = _as_float(raw.get("calories"))
            if calories is not None and not (0.0 < calories <= 5000.0):
                calories = None

            def bounded(key: str, low: float, high: float) -> float | None:
                value = _as_float(raw.get(key))
                if value is None or not (low <= value <= high):
                    return None
                return value

            bbox_raw = raw.get("bbox")
            bbox_present = bbox_raw not in (None, "", [])
            bbox = (
                normalize_bbox(bbox_raw, bbox_format)
                if bbox_present
                else None
            )
            observations.append(
                {
                    "run": run_index,
                    "name_raw": raw_name,
                    "name": canonical,
                    "name_key": _norm_name(canonical),
                    "category": str(raw.get("category") or "").strip(),
                    "grams": grams,
                    "grams_range": _parse_range(raw.get("grams_range"), 0.1, 3000.0),
                    "calories": calories,
                    "calories_range": _parse_range(
                        raw.get("calories_range"), 0.0, 5000.0
                    ),
                    "protein_g": bounded("protein_g", 0.0, 500.0),
                    "fat_g": bounded("fat_g", 0.0, 500.0),
                    "carbs_g": bounded("carbs_g", 0.0, 500.0),
                    "sodium_mg": bounded("sodium_mg", 0.0, 20000.0),
                    "confidence": bounded("confidence", 0.0, 1.0),
                    "bbox": bbox,
                    "bbox_invalid": bbox_present and bbox is None,
                    "portion_label": str(raw.get("portion_label") or "").strip(),
                    "units": _serialize_units(raw.get("units")),
                    "assumptions": _clean_assumptions(raw.get("assumptions")),
                }
            )
    return observations


def aggregate_dish(
    name: str,
    observations: Sequence[dict[str, Any]],
    votes: int,
    n_ok: int,
    options: LabelOptions,
    seed_by_name: dict[str, bd.Food],
) -> tuple[dict[str, str] | None, list[str], list[str], tuple[float, float]]:
    """Aggregate one voted dish into a CSV row (strings) plus flags/details."""

    flags: list[str] = []
    details: list[str] = []
    sort_key = (1.0, 1.0)

    def add_flag(code: str, detail: str = "") -> None:
        if code not in flags:
            flags.append(code)
        if detail:
            details.append(detail)

    seed_food = seed_by_name.get(name) if options.nutrition_backfill else None

    gram_points = [o["grams"] for o in observations if o["grams"] is not None]
    if not gram_points:
        return None, ["invalid_grams"], [f"「{name}」没有有效的克数"], sort_key
    grams_raw = _median(gram_points)
    grams = max(1.0, min(3000.0, float(bd.number(grams_raw, 1))))

    gram_low_hints = [o["grams_range"][0] for o in observations if o["grams_range"]]
    gram_high_hints = [o["grams_range"][1] for o in observations if o["grams_range"]]
    low_raw, high_raw = _aggregate_range(
        gram_points, gram_low_hints, gram_high_hints, grams, 0.1, 3000.0
    )
    grams_min, grams_max = _finalize_range(
        grams, low_raw, high_raw, 0.1, 3000.0, 1
    )

    kcal_points = [o["calories"] for o in observations if o["calories"] is not None]
    kcal_median = _median(kcal_points) if kcal_points else None
    kcal_low_hints = [o["calories_range"][0] for o in observations if o["calories_range"]]
    kcal_high_hints = [
        o["calories_range"][1] for o in observations if o["calories_range"]
    ]
    kcal_low_raw, kcal_high_raw = (0.0, 0.0)
    if kcal_points and kcal_median is not None:
        kcal_low_raw, kcal_high_raw = _aggregate_range(
            kcal_points,
            kcal_low_hints,
            kcal_high_hints,
            kcal_median,
            0.0,
            5000.0,
        )

    nutrition_fields = ("protein_g", "fat_g", "carbs_g", "sodium_mg")
    medians: dict[str, float] = {}
    missing_fields: list[str] = []
    for field in nutrition_fields:
        values = [o[field] for o in observations if o[field] is not None]
        if values:
            medians[field] = _median(values)
        else:
            missing_fields.append(field)

    cal_low: float | None = None
    cal_high: float | None = None
    if seed_food is not None:
        nutrition = bd.nutrition_for(seed_food, grams)
        calories = int(nutrition["calories"])
        protein = float(nutrition["protein_g"])
        fat = float(nutrition["fat_g"])
        carbs = float(nutrition["carbs_g"])
        sodium = int(nutrition["sodium_mg"])
        if kcal_median is not None and kcal_median > 0:
            diff = abs(calories - kcal_median) / kcal_median
            if diff > SEED_KCAL_MISMATCH_RATIO:
                add_flag(
                    "seed_kcal_mismatch",
                    f"「{name}」热量：教师中位 {bd.round_half_up(kcal_median)} kcal，"
                    f"本地库按 {bd.number(grams, 1)}g 算 {calories} kcal（差 {round(diff * 100)}%）",
                )
            ratio = calories / kcal_median
            cal_low, cal_high = _finalize_range(
                calories,
                kcal_low_raw * ratio,
                kcal_high_raw * ratio,
                0.0,
                5000.0,
                0,
            )
    else:
        if kcal_median is None:
            return None, ["invalid_calories"], [f"「{name}」没有有效的热量"], sort_key
        calories = int(bd.round_half_up(kcal_median))
        protein = float(bd.number(medians.get("protein_g", 0.0), 1))
        fat = float(bd.number(medians.get("fat_g", 0.0), 1))
        carbs = float(bd.number(medians.get("carbs_g", 0.0), 1))
        sodium = int(bd.round_half_up(medians.get("sodium_mg", 0.0)))
        cal_low, cal_high = _finalize_range(
            calories, kcal_low_raw, kcal_high_raw, 0.0, 5000.0, 0
        )
        if missing_fields:
            add_flag(
                "incomplete_nutrition",
                f"「{name}」缺少 {'、'.join(missing_fields)}，按 0 填",
            )
        if options.nutrition_backfill:
            add_flag(
                "nutrition_from_teacher",
                f"「{name}」不在本地食物库，营养取教师中位数",
            )
        if not missing_fields:
            atwater = 4 * protein + 9 * fat + 4 * carbs
            if calories > 0 and abs(atwater - calories) / calories > ATWATER_MISMATCH_RATIO:
                add_flag(
                    "atwater_mismatch",
                    f"「{name}」kcal {calories} 与 4P+9F+4C={bd.round_half_up(atwater)} "
                    f"偏差 {round(abs(atwater - calories) / calories * 100)}%",
                )

    if n_ok == 1:
        conf_values = [
            o["confidence"] for o in observations if o["confidence"] is not None
        ]
        confidence = _median(conf_values) if conf_values else 0.6
    else:
        name_ratio = votes / n_ok

        def value_agreement(points: Sequence[float], point: float) -> float:
            if len(points) < 2 or point <= 0:
                return 0.5
            spread = percentile(points, 0.75) - percentile(points, 0.25)
            return max(0.0, min(1.0, 1.0 - spread / point))

        gram_agreement = value_agreement(gram_points, grams_raw)
        if kcal_median is not None and kcal_median > 0:
            kcal_agreement = value_agreement(kcal_points, kcal_median)
        else:
            kcal_agreement = gram_agreement
        confidence = 0.5 * name_ratio + 0.5 * ((gram_agreement + kcal_agreement) / 2)
    confidence = round(max(0.0, min(1.0, confidence)), 2)
    if confidence < options.min_confidence:
        add_flag(
            "low_confidence",
            f"「{name}」置信度 {confidence:.2f} < {options.min_confidence:g}",
        )

    if len(gram_points) >= 2 and grams_raw > 0:
        gram_iqr = percentile(gram_points, 0.75) - percentile(gram_points, 0.25)
        if gram_iqr / grams_raw > NUMERIC_DISAGREEMENT_GRAMS:
            add_flag(
                "numeric_disagreement",
                f"「{name}」克数分歧大（IQR/中位 {round(gram_iqr / grams_raw * 100)}%）",
            )
    if len(kcal_points) >= 2 and kcal_median is not None and kcal_median > 0:
        kcal_iqr = percentile(kcal_points, 0.75) - percentile(kcal_points, 0.25)
        if kcal_iqr / kcal_median > NUMERIC_DISAGREEMENT_KCAL:
            add_flag(
                "numeric_disagreement",
                f"「{name}」热量分歧大（IQR/中位 {round(kcal_iqr / kcal_median * 100)}%）",
            )

    if len(gram_points) >= 3 and len(kcal_points) >= 3:
        def is_multiple(value: float) -> bool:
            quotient = value / ROUND_NUMBER_STEP
            return abs(quotient - round(quotient)) < 1e-6

        gram_ratio = sum(1 for value in gram_points if is_multiple(value)) / len(
            gram_points
        )
        kcal_ratio = sum(1 for value in kcal_points if is_multiple(value)) / len(
            kcal_points
        )
        if gram_ratio >= ROUND_NUMBER_MIN_RATIO and kcal_ratio >= ROUND_NUMBER_MIN_RATIO:
            add_flag(
                "round_numbers",
                f"「{name}」克数/热量几乎都是 {int(ROUND_NUMBER_STEP)} 的倍数，疑似凑整",
            )

    if seed_food is not None:
        category = seed_food.category
    else:
        category_counts = Counter(
            o["category"]
            for o in observations
            if o["category"] in bd.ALLOWED_CATEGORIES
        )
        if category_counts:
            order = {value: index for index, value in enumerate(bd.ALLOWED_CATEGORIES)}
            category = sorted(
                category_counts.items(), key=lambda item: (-item[1], order[item[0]])
            )[0][0]
        else:
            category = "菜品"
            add_flag(
                "category_fallback",
                f"「{name}」category 缺失或非法，回退为「菜品」",
            )

    unit_candidates = [o["units"] for o in observations if o["units"]]
    units_text = ""
    if unit_candidates:
        unit_counts = Counter(unit_candidates)
        units_text = sorted(unit_counts.items(), key=lambda item: (-item[1], item[0]))[
            0
        ][0]
    elif seed_food is not None:
        units_text = _serialize_units([unit.as_dict() for unit in seed_food.units])
    portion_label = _most_common_text([o["portion_label"] for o in observations])
    if not portion_label and seed_food is not None:
        portion_label = seed_food.portion_label

    bbox_boxes = [o["bbox"] for o in observations if o["bbox"] is not None]
    invalid_bbox_count = sum(1 for o in observations if o.get("bbox_invalid"))
    box: list[float] | None = None
    if bbox_boxes:
        if len(bbox_boxes) == 1:
            if n_ok >= 3:
                add_flag(
                    "bbox_unreliable",
                    f"「{name}」仅 1/{n_ok} 次给出 bbox，已省略",
                )
            else:
                box = bbox_boxes[0]
        else:
            medoid_index = max(
                range(len(bbox_boxes)),
                key=lambda idx: sum(
                    bbox_iou(bbox_boxes[idx], other) for other in bbox_boxes
                ),
            )
            medoid = bbox_boxes[medoid_index]
            support = [
                candidate
                for candidate in bbox_boxes
                if bbox_iou(candidate, medoid) >= BBOX_IOU_THRESHOLD
            ]
            required = max(2, len(bbox_boxes) // 2 + 1)
            if len(support) >= required:
                candidate_box = [
                    round(_median([candidate[k] for candidate in support]), 4)
                    for k in range(4)
                ]
                box = _clean_bbox(
                    candidate_box[0], candidate_box[1], candidate_box[2], candidate_box[3]
                )
            if box is None:
                add_flag(
                    "bbox_unreliable",
                    f"「{name}」各次 bbox 不一致，已省略",
                )
    if invalid_bbox_count:
        add_flag(
            "bbox_unreliable",
            f"「{name}」有 {invalid_bbox_count} 个 bbox 无法解析",
        )
    bbox_text = ""
    if box is not None:
        bbox_text = ",".join(str(bd.number(value, 4)) for value in box)
        sort_key = (box[1], box[0])

    assumptions: list[str] = []
    for observation in observations:
        for item in observation["assumptions"]:
            if item not in assumptions:
                assumptions.append(item)
    assumptions = assumptions[:6]
    if seed_food is not None and bd.PROFILE_ASSUMPTION not in assumptions:
        assumptions.append(bd.PROFILE_ASSUMPTION)
    if not assumptions:
        assumptions = [DEFAULT_ASSUMPTION]
    assumptions_text = "|".join(item.replace("\n", " ") for item in assumptions)

    row = {
        "dish_name": name,
        "category": category,
        "grams": str(bd.number(grams, 1)),
        "calories": str(calories),
        "protein_g": str(bd.number(protein, 1)),
        "fat_g": str(bd.number(fat, 1)),
        "carbs_g": str(bd.number(carbs, 1)),
        "sodium_mg": str(sodium),
        "portion_label": portion_label,
        "units": units_text,
        "bbox": bbox_text,
        "confidence": str(bd.number(confidence, 2)),
        "assumptions": assumptions_text,
        "grams_min": "" if grams_min is None else str(bd.number(grams_min, 1)),
        "grams_max": "" if grams_max is None else str(bd.number(grams_max, 1)),
        "calories_min": ""
        if cal_low is None
        else str(int(bd.round_half_up(cal_low))),
        "calories_max": ""
        if cal_high is None
        else str(int(bd.round_half_up(cal_high))),
    }
    return row, flags, details, sort_key


def aggregate_image(
    *,
    image: str,
    runs: Sequence[dict[str, Any] | None],
    total_runs: int,
    alias_map: dict[str, str],
    seed_by_name: dict[str, bd.Food],
    options: LabelOptions,
    image_error: str = "",
    run_errors: Sequence[str] = (),
) -> dict[str, Any]:
    """Aggregate the teacher answers for one image into CSV rows + flags."""

    flags: list[str] = []
    details: list[str] = []

    def add_flag(code: str, detail: str = "") -> None:
        if code not in flags:
            flags.append(code)
        if detail:
            details.append(detail)

    successful = [
        payload
        for payload in runs
        if isinstance(payload, dict) and isinstance(payload.get("dishes"), list)
    ]
    n_ok = len(successful)
    note = _most_common_text([payload.get("note") for payload in successful])
    quality = _most_common_text(
        [payload.get("image_quality") for payload in successful]
    )

    def empty_result() -> dict[str, Any]:
        return {
            "image": image,
            "rows": [],
            "flags": flags,
            "details": details,
            "successful_runs": n_ok,
            "total_runs": total_runs,
            "note": note,
            "image_quality": quality,
            "dishes": [],
        }

    first_error = next(
        (str(error).strip() for error in run_errors if str(error).strip()), ""
    )
    if n_ok == 0:
        if image_error:
            add_flag("image_unreadable", image_error)
        else:
            detail = "全部教师调用失败"
            if first_error:
                detail += f": {first_error[:300]}"
            add_flag("all_runs_failed", detail)
        return empty_result()
    if n_ok < total_runs:
        detail = f"{total_runs - n_ok}/{total_runs} 次调用失败"
        if first_error:
            detail += f": {first_error[:200]}"
        add_flag("runs_failed", detail)

    def run_names(payload: dict[str, Any]) -> set[str]:
        names: set[str] = set()
        for raw in payload.get("dishes") or []:
            if not isinstance(raw, dict):
                continue
            raw_name = str(raw.get("name") or "").strip()
            if not raw_name:
                continue
            canonical = alias_map.get(_norm_name(raw_name), raw_name)
            names.add(_norm_name(canonical))
        return names

    per_run_names = [run_names(payload) for payload in successful]
    zero_runs = [names for names in per_run_names if not names]
    if len(zero_runs) == n_ok:
        add_flag("non_food", note or "所有教师返回 dishes=[]")
        return empty_result()
    if zero_runs:
        add_flag("food_detection_disagrees", f"{len(zero_runs)}/{n_ok} 次未识别到食物")
    dish_counts = Counter(len(names) for names in per_run_names if names)
    if len(dish_counts) > 1:
        add_flag(
            "dish_count_varies",
            "各次菜品数: "
            + ", ".join(f"{count}道×{times}次" for count, times in sorted(dish_counts.items())),
        )

    observations = extract_observations(successful, alias_map, options.bbox_format)
    groups: dict[str, list[dict[str, Any]]] = {}
    for observation in observations:
        groups.setdefault(observation["name_key"], []).append(observation)
    if not groups:
        add_flag("all_dishes_dropped", "教师输出里没有可用的菜名")
        return empty_result()

    votes = {
        key: len({observation["run"] for observation in obs})
        for key, obs in groups.items()
    }
    majority = n_ok // 2 + 1
    accepted_keys = [key for key, count in votes.items() if count >= majority]
    if not accepted_keys:
        top_vote = max(votes.values())
        first_run = {
            key: min(observation["run"] for observation in obs)
            for key, obs in groups.items()
        }
        accepted_keys = [
            sorted(
                (key for key, count in votes.items() if count == top_vote),
                key=lambda key: (first_run[key], key),
            )[0]
        ]
        best_name = _most_common_text(
            [observation["name"] for observation in groups[accepted_keys[0]]]
        )
        add_flag(
            "name_no_majority",
            f"菜名无多数票，暂用「{best_name}」({top_vote}/{n_ok})",
        )
    else:
        dropped = [key for key in groups if key not in accepted_keys]
        if dropped:
            dropped_names = "、".join(
                sorted(
                    _most_common_text(
                        [observation["name"] for observation in groups[key]]
                    )
                    for key in dropped
                )
            )
            add_flag("low_vote_dishes", f"低票菜名已丢弃: {dropped_names}")

    accepted_keys.sort(
        key=lambda key: (
            min(observation["run"] for observation in groups[key]),
            key,
        )
    )
    rows_with_sort: list[tuple[tuple[float, float], dict[str, str]]] = []
    for key in accepted_keys:
        observations_for_dish = groups[key]
        name = _most_common_text(
            [observation["name"] for observation in observations_for_dish]
        )
        row, dish_flags, dish_details, dish_sort = aggregate_dish(
            name,
            observations_for_dish,
            votes[key],
            n_ok,
            options,
            seed_by_name,
        )
        for code in dish_flags:
            if code not in flags:
                flags.append(code)
        details.extend(dish_details)
        if row is None:
            if "dish_dropped" not in flags:
                flags.append("dish_dropped")
            continue
        row["image"] = image
        row["note"] = note
        row["image_quality"] = quality
        try:
            bvd.build_dish({column: str(value) for column, value in row.items()})
        except bd.DatasetError as exc:
            if "dish_dropped" not in flags:
                flags.append("dish_dropped")
            details.append(f"「{name}」校验失败: {exc}")
            continue
        rows_with_sort.append((dish_sort, row))

    rows_with_sort.sort(
        key=lambda item: (item[0][0], item[0][1], item[1]["dish_name"])
    )
    rows = [row for _, row in rows_with_sort]
    if not rows and accepted_keys:
        if "all_dishes_dropped" not in flags:
            flags.append("all_dishes_dropped")
        details.append("所有候选菜品都未通过校验")

    return {
        "image": image,
        "rows": rows,
        "flags": flags,
        "details": details,
        "successful_runs": n_ok,
        "total_runs": total_runs,
        "note": note,
        "image_quality": quality,
        "dishes": [row["dish_name"] for row in rows],
    }


# ---------------------------------------------------------------------------
# Orchestration
# ---------------------------------------------------------------------------


def discover_images(images_dir: Path, limit: int | None = None) -> list[str]:
    found: list[str] = []
    for path in images_dir.rglob("*"):
        if not path.is_file() or path.name.startswith("."):
            continue
        if path.suffix.lower() not in IMAGE_MIME_TYPES:
            continue
        found.append(path.relative_to(images_dir).as_posix())
    found.sort()
    if limit is not None:
        if limit < 0:
            raise ValueError("--limit 不能为负")
        found = found[:limit]
    return found


def write_csv(path: Path, columns: Sequence[str], rows: Sequence[dict[str, str]]) -> None:
    with path.open("w", encoding="utf-8-sig", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(columns), extrasaction="ignore")
        writer.writeheader()
        for row in rows:
            writer.writerow({column: row.get(column, "") for column in columns})


def auto_label(
    *,
    images_dir: Path,
    out_dir: Path,
    base_url: str,
    model: str,
    api_key: str = "",
    samples: int = 3,
    temperature: float = 0.7,
    concurrency: int = 4,
    timeout: float = 120.0,
    retries: int = 2,
    retry_delay: float = 2.0,
    max_tokens: int = 1200,
    seed_foods_path: Path | None = None,
    aliases_path: Path | None = None,
    ai_service_path: Path | None = None,
    limit: int | None = None,
    resume: bool = False,
    name_hints: bool = True,
    nutrition_backfill: bool = True,
    response_format: str = "json_object",
    extra_body: dict[str, Any] | None = None,
    min_confidence: float = 0.6,
    bbox_format: str = "auto",
    user_agent: str = DEFAULT_USER_AGENT,
    session_id: str = "",
    extra_headers: dict[str, str] | None = None,
    image_hints: dict[str, str] | None = None,
    quiet: bool = False,
) -> dict[str, Any]:
    """Run the full auto-labeling pipeline and return the report dict."""

    repo_root = Path(__file__).resolve().parents[2]
    images_dir = Path(images_dir)
    out_dir = Path(out_dir)
    seed_foods_path = Path(seed_foods_path or repo_root / "assets" / "seed_foods.json")
    ai_service_path = Path(
        ai_service_path
        or repo_root / "lib" / "core" / "services" / "ai_service.dart"
    )
    if samples < 1:
        raise ValueError("--samples 必须 >= 1")
    if concurrency < 1:
        raise ValueError("--concurrency 必须 >= 1")
    if max_tokens < 1:
        raise ValueError("--max-tokens 必须 >= 1")
    if response_format not in ("json_object", "none"):
        raise ValueError("--response-format 只能是 json_object 或 none")
    if bbox_format not in ("auto", "xywh", "xyxy"):
        raise ValueError("--bbox-format 只能是 auto / xywh / xyxy")
    if extra_body is not None and not isinstance(extra_body, dict):
        raise ValueError("--extra-body 应为 JSON 对象")
    if extra_headers is not None and not isinstance(extra_headers, dict):
        raise ValueError("extra_headers 应为字典")
    image_hints = image_hints or {}
    normalized_base = normalize_base_url(base_url)
    if not normalized_base.startswith(("http://", "https://")):
        raise ValueError(f"Base URL 无效（需要 http:// 或 https://）: {base_url!r}")
    if not str(model or "").strip():
        raise ValueError("需要 --model")
    if not images_dir.is_dir():
        raise bd.DatasetError(f"找不到图片目录: {images_dir}")

    prompts = bd.load_prompts(ai_service_path)
    foods, _skipped = bd.load_foods(seed_foods_path)
    seed_by_name = {food.name: food for food in foods}
    alias_map, alias_hints = build_alias_map(foods, read_aliases(aliases_path))
    user_text = build_label_user_text(
        foods, alias_hints, include_names=name_hints
    )
    options = LabelOptions(
        nutrition_backfill=nutrition_backfill,
        min_confidence=min_confidence,
        bbox_format=bbox_format,
    )

    image_rels = discover_images(images_dir, limit)
    if not image_rels:
        raise bd.DatasetError(
            f"{images_dir} 下没有支持的图片（jpg/jpeg/png/webp/bmp），或 --limit 截断后为空"
        )

    out_dir.mkdir(parents=True, exist_ok=True)
    raw_dir = out_dir / "raw"
    raw_dir.mkdir(parents=True, exist_ok=True)

    headers = {str(k): str(v) for k, v in (extra_headers or {}).items()}
    # Only attach x-opencode-session when explicitly requested; OpenCode Go's
    # gateway rejects chat requests that omit it.
    if session_id.strip():
        headers["x-opencode-session"] = session_id.strip()

    cfg = TeacherConfig(
        base_url=normalized_base,
        model=str(model).strip(),
        api_key=api_key.strip(),
        timeout=timeout,
        max_tokens=max_tokens,
        response_format=response_format,
        extra_body=extra_body,
        retries=max(0, retries),
        user_agent=user_agent or DEFAULT_USER_AGENT,
        extra_headers=headers,
    )
    system_prompt = prompts["systemPrompt"]

    aggregates: dict[str, dict[str, Any]] = {}
    completed = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=concurrency) as pool:
        futures = {
            pool.submit(
                _label_image,
                image_rel,
                images_dir,
                cfg,
                user_text,
                system_prompt,
                temperature,
                samples,
                raw_dir,
                resume,
                retry_delay,
                image_hints.get(image_rel, ""),
            ): image_rel
            for image_rel in image_rels
        }
        for future in concurrent.futures.as_completed(futures):
            image_rel = futures[future]
            try:
                raw_result = future.result()
            except Exception as exc:  # noqa: BLE001 - keep the batch running
                raw_result = {
                    "image": image_rel,
                    "runs": [],
                    "total_runs": samples,
                    "error": f"内部错误: {exc}",
                    "errors": [str(exc)],
                }
            agg = aggregate_image(
                image=image_rel,
                runs=raw_result.get("runs", []),
                total_runs=int(raw_result.get("total_runs", samples)),
                alias_map=alias_map,
                seed_by_name=seed_by_name,
                options=options,
                image_error=str(raw_result.get("error") or ""),
                run_errors=[
                    str(error)
                    for error in raw_result.get("errors", [])
                    if str(error).strip()
                ],
            )
            aggregates[image_rel] = agg
            completed += 1
            if not quiet:
                status = ",".join(agg["flags"]) if agg["flags"] else "ok"
                print(
                    f"[{completed}/{len(image_rels)}] {image_rel}: "
                    f"{len(agg['rows'])} 道菜（{status}）",
                    flush=True,
                )

    ordered = [aggregates[image_rel] for image_rel in sorted(aggregates)]
    label_rows: list[dict[str, str]] = [
        row for agg in ordered for row in agg["rows"]
    ]
    review_rows: list[dict[str, str]] = []
    flag_counts: Counter[str] = Counter()
    for agg in ordered:
        for code in agg["flags"]:
            flag_counts[code] += 1
        if not agg["flags"]:
            continue
        details = " | ".join(
            detail.replace("\n", " ").replace("\r", " ")
            for detail in agg["details"]
            if detail
        )
        review_rows.append(
            {
                "image": agg["image"],
                "flags": ";".join(agg["flags"]),
                "details": details,
                "successful_runs": str(agg["successful_runs"]),
                "total_runs": str(agg["total_runs"]),
                "dish_count": str(len(agg["rows"])),
                "dishes": ";".join(agg["dishes"]),
                "image_quality": agg["image_quality"],
                "note": agg["note"],
            }
        )

    labels_path = out_dir / "vision_labels.auto.csv"
    review_path = out_dir / "review_queue.csv"
    write_csv(labels_path, CSV_COLUMNS, label_rows)
    write_csv(review_path, REVIEW_COLUMNS, review_rows)

    total_runs_all = sum(agg["total_runs"] for agg in ordered)
    ok_runs = sum(agg["successful_runs"] for agg in ordered)
    report: dict[str, Any] = {
        "model": cfg.model,
        "base_url": normalized_base,
        "samples": samples,
        "temperature": temperature,
        "images_total": len(ordered),
        "images_with_labels": sum(1 for agg in ordered if agg["rows"]),
        "images_in_review_queue": len(review_rows),
        "non_food_images": flag_counts.get("non_food", 0),
        "dishes": len(label_rows),
        "seed_backfilled_dishes": sum(
            1
            for row in label_rows
            if bd.PROFILE_ASSUMPTION in row.get("assumptions", "")
        ),
        "flags": {code: flag_counts[code] for code in sorted(flag_counts)},
        "runs": {
            "total": total_runs_all,
            "ok": ok_runs,
            "failed": total_runs_all - ok_runs,
        },
        "options": {
            "bbox_format": bbox_format,
            "nutrition_backfill": nutrition_backfill,
            "name_hints": name_hints,
            "min_confidence": min_confidence,
            "user_agent": user_agent,
            "extra_body": extra_body,
            "has_session_header": any(
                k.lower() == "x-opencode-session" for k in (cfg.extra_headers or {})
            ),
        },
        "files": {
            "labels": labels_path.name,
            "review_queue": review_path.name,
            "raw_dir": raw_dir.name,
            "report": "auto_label_report.json",
        },
    }
    _write_json(out_dir / "auto_label_report.json", report)

    if not quiet:
        print(
            f"完成：{report['images_total']} 张图，{report['dishes']} 道菜"
            f"（本地库回填 {report['seed_backfilled_dishes']} 道），"
            f"待复核 {report['images_in_review_queue']} 张 -> {labels_path}"
        )
    return report


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def parse_args(argv: Sequence[str] | None = None) -> argparse.Namespace:
    repo_root = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(
        description="用强 VLM（OpenAI 兼容接口）为食物照片生成 visual LoRA 训练数据的预标注。",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__,
    )
    parser.add_argument("--images-dir", type=Path, required=True, help="图片目录（可递归）")
    parser.add_argument("--out-dir", type=Path, required=True, help="输出目录")
    parser.add_argument(
        "--base-url",
        default=os.environ.get("FOOD_LABEL_BASE_URL", ""),
        help="OpenAI 兼容 Base URL，例如 https://dashscope.aliyuncs.com/compatible-mode/v1",
    )
    parser.add_argument(
        "--model",
        default=os.environ.get("FOOD_LABEL_MODEL", ""),
        help="教师模型名，例如 qwen4-max",
    )
    parser.add_argument(
        "--api-key-env",
        default="FOOD_LABEL_API_KEY",
        help="读取 API Key 的环境变量名（默认 FOOD_LABEL_API_KEY；本机服务可留空不设）",
    )
    parser.add_argument("--samples", type=int, default=3, help="每张图采样次数（默认 3）")
    parser.add_argument("--temperature", type=float, default=0.7, help="采样温度（默认 0.7）")
    parser.add_argument("--concurrency", type=int, default=4, help="图片并发数（默认 4）")
    parser.add_argument("--timeout", type=float, default=120.0, help="单次请求超时秒数")
    parser.add_argument("--retries", type=int, default=2, help="单次调用失败后的重试次数")
    parser.add_argument("--retry-delay", type=float, default=2.0, help="重试基础等待秒数")
    parser.add_argument("--max-tokens", type=int, default=1200, help="单次输出 token 上限")
    parser.add_argument(
        "--seed-foods",
        type=Path,
        default=repo_root / "assets" / "seed_foods.json",
        help="本地食物库（用于规范菜名与营养回填）",
    )
    parser.add_argument(
        "--aliases",
        type=Path,
        default=None,
        help='额外别名 JSON，格式：{"西红柿炒蛋": "番茄炒蛋"}',
    )
    parser.add_argument(
        "--ai-service",
        type=Path,
        default=repo_root / "lib" / "core" / "services" / "ai_service.dart",
        help="从 ai_service.dart 抽取 App 的照片系统提示词",
    )
    parser.add_argument("--limit", type=int, default=None, help="只处理前 N 张图（按路径排序）")
    parser.add_argument("--resume", action="store_true", help="复用 raw/ 中已成功的调用，重试失败项")
    parser.add_argument("--no-name-hints", action="store_true", help="不在提示词里附带 544 个规范菜名")
    parser.add_argument(
        "--no-nutrition-backfill",
        action="store_true",
        help="不回填本地食物库营养，直接使用教师中位数",
    )
    parser.add_argument(
        "--response-format",
        choices=("json_object", "none"),
        default="json_object",
        help="是否发送 response_format=json_object（供应商不支持时选 none）",
    )
    parser.add_argument(
        "--extra-body",
        default="",
        help='附加到请求体的 JSON 对象，例如 \'{"enable_thinking": false}\'',
    )
    parser.add_argument(
        "--reasoning-effort",
        choices=("none", "minimal", "low", "medium", "high"),
        default="",
        help=(
            "写入请求体 reasoning_effort（合并进 --extra-body）；"
            "如 OpenCode Go 的 deepseek-v4.1-flash 关思考用 none，"
            "免去 PowerShell 5.1 传 JSON 的引号转义问题"
        ),
    )
    parser.add_argument(
        "--min-confidence",
        type=float,
        default=0.6,
        help="低于该置信度标记 low_confidence（默认 0.6）",
    )
    parser.add_argument(
        "--bbox-format",
        choices=("auto", "xywh", "xyxy"),
        default="auto",
        help="教师 bbox 坐标格式（auto 会识别 0-1000 的 xyxy）",
    )
    parser.add_argument(
        "--user-agent",
        default=DEFAULT_USER_AGENT,
        help=f"请求 User-Agent（默认 {DEFAULT_USER_AGENT}；部分网关会拒绝 Python-urllib 默认 UA）",
    )
    parser.add_argument(
        "--session-id",
        default=os.environ.get("FOOD_LABEL_SESSION_ID", ""),
        help="会话 ID，作为 x-opencode-session 头发送（OpenCode Go 网关必需）",
    )
    parser.add_argument(
        "--image-hints",
        type=Path,
        default=None,
        help='图片软标签提示 JSON（相对路径→来源类名），如 fetch_chinesefoodnet 生成的 image_hints.json',
    )
    parser.add_argument(
        "--extra-headers",
        default="",
        help='附加请求头 JSON，例如 \'{"x-opencode-session": "label-batch-1"}\'',
    )
    parser.add_argument("--quiet", action="store_true", help="不打印进度")
    return parser.parse_args(argv)


def main(argv: Sequence[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        extra_body = None
        if args.extra_body.strip():
            extra_body = json.loads(args.extra_body)
            if not isinstance(extra_body, dict):
                raise ValueError("--extra-body 应为 JSON 对象")
        if args.reasoning_effort:
            extra_body = dict(extra_body or {})
            extra_body["reasoning_effort"] = args.reasoning_effort
        extra_headers = None
        if args.extra_headers.strip():
            extra_headers = json.loads(args.extra_headers)
            if not isinstance(extra_headers, dict):
                raise ValueError("--extra-headers 应为 JSON 对象")
        image_hints = None
        if args.image_hints is not None:
            image_hints = json.loads(args.image_hints.read_text(encoding="utf-8"))
            if not isinstance(image_hints, dict):
                raise ValueError("--image-hints 应为 JSON 对象")
        api_key = os.environ.get(args.api_key_env, "") if args.api_key_env else ""
        auto_label(
            images_dir=args.images_dir,
            out_dir=args.out_dir,
            base_url=args.base_url,
            model=args.model,
            api_key=api_key,
            samples=args.samples,
            temperature=args.temperature,
            concurrency=args.concurrency,
            timeout=args.timeout,
            retries=args.retries,
            retry_delay=args.retry_delay,
            max_tokens=args.max_tokens,
            seed_foods_path=args.seed_foods,
            aliases_path=args.aliases,
            ai_service_path=args.ai_service,
            limit=args.limit,
            resume=args.resume,
            name_hints=not args.no_name_hints,
            nutrition_backfill=not args.no_nutrition_backfill,
            response_format=args.response_format,
            extra_body=extra_body,
            min_confidence=args.min_confidence,
            bbox_format=args.bbox_format,
            user_agent=args.user_agent,
            session_id=args.session_id,
            extra_headers=extra_headers,
            image_hints=image_hints,
            quiet=args.quiet,
        )
    except (bd.DatasetError, ValueError, OSError, LabelApiError) as exc:
        print(f"自动标注失败: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
