#!/usr/bin/env python3
"""Run the pinned integer TinyStories model on restricted prompt token vectors."""
from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
REF = ROOT / "third_party" / "tiny-llm-fpga" / "ref"
sys.path.insert(0, str(REF))

from qgate import load_model, quantize_all  # noqa: E402
from intmodel import QCache, forward_int2, make_int_weights  # noqa: E402
from int_nl import fx, make_rope_tables  # noqa: E402


def run(ids: list[int], cfg, iw, rms, tabs) -> tuple[int, list[int]]:
    shape = (cfg["L"], cfg["seq"], cfg["kv_dim"])
    kc = QCache(shape, 9, 255)
    vc = QCache(shape, 7, 255)
    logits = None
    for pos, token in enumerate(ids):
        logits = forward_int2(cfg, iw, rms, tabs, token, pos, kc, vc)
    assert logits is not None
    label_ids = [447, 445, 457]
    scores = [int(logits[i]) for i in label_ids]
    best = max(range(3), key=lambda i: (scores[i], -i))
    return label_ids[best], scores


def main() -> None:
    config = json.loads((ROOT / "fixtures/generated/tokenizer_config.json").read_text())
    cfg, weights = load_model(str(ROOT / "artifacts/model/stories260K.bin"))
    quant = quantize_all(weights, cfg["L"])
    iw = make_int_weights(quant)
    rms = (fx(weights["rms_att"]), fx(weights["rms_ffn"]), fx(weights["rms_final"]))
    tabs = make_rope_tables(cfg["hs"], cfg["seq"])
    results = []
    for index in (0, 1, 0):
        token, scores = run(config["vectors"][index]["ids"], cfg, iw, rms, tabs)
        results.append({"vector": index, "token": token, "scores_ABC": scores,
                        "input_tokens": len(config["vectors"][index]["ids"])})
        print(f"REFERENCE vector={index} token={token} scores={scores}")
    out = ROOT / "fixtures/generated/model_expected.json"
    out.write_text(json.dumps({"sequence": results}, indent=2) + "\n")
    print(f"MODEL_REFERENCE_PASS {out}")


if __name__ == "__main__":
    main()
