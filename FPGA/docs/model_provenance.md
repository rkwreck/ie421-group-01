# Model and tokenizer provenance

The checkpoint and tokenizer are downloaded from `karpathy/tinyllamas`, directory `stories260K`, by `scripts/fetch_model.ps1` and verified before use:

| File | SHA-256 |
|---|---|
| `stories260K.bin` | `b0a507e7ad0f626624f17112325e66691f9076d622e1d3274d103d00299f2696` |
| `tok512.bin` | `037cb335abb25d1fa9e8ecae30ed2a3a8ace9302862ebcdc05d51a6bbb10c312` |
| `tok512.model` | `dfff07d929db979913f166ec94a6f5ecad4c70cfed8eb5c9cbe7e464455e46f5` |

The model header is dimension 64, hidden dimension 172, 5 layers, 8 query heads, 4 KV heads, vocabulary 512, sequence length 512. The RTL/quantization exporter is pinned to `Sanuka-cmd-net/tiny-llm-fpga` commit `22e901e1fd60d49edd8740c1bdb4f1da6ce7d67f`; its license remains in the fetched tree.

`scripts/model_reference.py` runs an independent integer forward pass over both generated prompts and records the actual A/B/C scores and winning token in `fixtures/generated/model_expected.json`. Re-running upstream exporters produced byte-identical ROM and golden files. The upstream integer reference agreed with its float token stream at 96.19% over 1024 positions; this is quantized-model agreement, not classifier accuracy.

The source-controlled patch and fetch-time mechanical normalization make every upstream RTL/testbench ROM path repository-relative, add a parameterized constrained three-label head, and strengthen the upstream top-level testbench pass/fail contract. Model binaries and fetched working trees remain ignored because redistribution rights were not independently established.
