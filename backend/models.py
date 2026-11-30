"""Model registry for MoshiVoice.

Each entry maps to a Hugging Face repo that contains the full set of files
needed by moshi_mlx (model weights, sentencepiece tokenizer, Mimi codec).
The backend downloads them into the standard HF cache on demand.
"""

MODELS = [
    {
        "id": "moshiko-mlx-q4",
        "label": "MoshiKo Q4 — Fast",
        "hf_repo": "kyutai/moshiko-mlx-q4",
        "quantized": 4,
        "size_gb": 5.19,
        "description": "Original Moshi (7B), 4-bit quantized. Fastest option.",
    },
    {
        "id": "moshiko-mlx-q8",
        "label": "MoshiKo Q8 — Quality",
        "hf_repo": "kyutai/moshiko-mlx-q8",
        "quantized": 8,
        "size_gb": 8.55,
        "description": "Original Moshi (7B), 8-bit quantized. Better quality.",
    },
    {
        "id": "moshika-mlx-q4",
        "label": "MoshiKa Q4 — Fast",
        "hf_repo": "kyutai/moshika-mlx-q4",
        "quantized": 4,
        "size_gb": 5.19,
        "description": "Newer MoshiKa variant, 4-bit quantized.",
    },
    {
        "id": "moshika-mlx-q8",
        "label": "MoshiKa Q8 — Quality",
        "hf_repo": "kyutai/moshika-mlx-q8",
        "quantized": 8,
        "size_gb": 8.55,
        "description": "Newer MoshiKa variant, 8-bit quantized.",
    },
]

MODEL_BY_ID = {m["id"]: m for m in MODELS}


def get_model(model_id: str) -> dict | None:
    return MODEL_BY_ID.get(model_id)
