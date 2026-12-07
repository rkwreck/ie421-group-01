# IE421 Group 01 — SmartNIC LLM benchmark

Software starting point for comparing an FPGA SmartNIC inference pipeline with cloud TPU inference. The current implementation provides Rini's host/server software path and a verified **CPU reference**. TPU and FPGA performance are not measured yet.

## What works

- Validated synthetic market snapshots and deterministic prompt construction.
- HTTP request/response transport, plus a separate no-inference echo baseline.
- A mock backend for fast development and a real Hugging Face CPU backend.
- Pinned Qwen2.5-0.5B-Instruct model revision, Qwen chat formatting, greedy generation, and exported reference input token IDs.
- Stage timings, server first-token timing, client round-trip latency, p50/p95/p99, and throughput reports.
- Unit and localhost integration tests, with a GitHub Actions workflow.

**Verified locally:** 8 tests passed; 30 mock benchmark requests and 9 real CPU benchmark requests completed. All 9 real responses were valid labels. These three short input fixtures are a functional smoke workload, not a trading-accuracy test or a representative performance study. The model returned BUY for all three fixture snapshots; bid/ask-size skew is not a ground-truth label.

**Still needed:** actual CME SBE decoding, a shared packet generator/wire contract, FPGA IP/model feasibility, a precision matched across architectures, cloud TPU access and deployment, and a larger experiment matrix. No paid cloud resources were created. See [the team plan](docs/TEAM_PLAN.md).

## Quick start — no model download

Python 3.10+ is sufficient for the mock path. Clone the repo, enter it, and run:

```sh
git clone https://github.com/rkwreck/ie421-group-01.git
cd ie421-group-01
python3 -m unittest discover -s tests -v
python3 -m nic_pipeline.smoke
```

Smoke starts a temporary localhost server, sends the fixture snapshots, writes `results/smoke/`, and shuts down. Its backend always returns HOLD as a transport fixture. Mock token counts and TTFT are null.

For separate server and client processes:

```sh
# Terminal 1
python3 -m nic_pipeline.server
# Terminal 2
python3 -m nic_pipeline.benchmark --repeats 100 --warmup 5 --out results/run-001
```

The server defaults to 127.0.0.1:8000. It is a single-worker prototype. For a remote VM, retain the private binding and connect through an SSH tunnel; the HTTP server itself does not provide TLS or authentication. The benchmark fails on HTTP/transport errors rather than estimating an error rate from an incomplete run.

## Run the real CPU baseline

The selected model is [Qwen/Qwen2.5-0.5B-Instruct](https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct), revision `7ae557604adf67be50417f59c2c2f167def9a775`. It has about 0.49B parameters and its model card specifies Apache-2.0. Model weights are fetched from Hugging Face, not committed here. Allow roughly 1 GB for the download plus dependencies and several GB of runtime memory.

```sh
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -e '.[cpu]'
python -m nic_pipeline.cpu_smoke --config config/baseline.json
```

That command loads the pinned model once, exports `contracts/baseline-tokens.json`, runs two warmup requests plus a separately recorded first request, benchmarks 9 measured requests, and writes `results/cpu/`. Output files at the selected paths are replaced. To retain a prior run, pass `--out results/cpu-002`.

For a persistent real-model server:

```sh
python -m nic_pipeline.server --backend hf-cpu --config config/baseline.json
# In another terminal, with the environment active:
python -m nic_pipeline.benchmark --repeats 10 --warmup 5 --out results/cpu-002
```

The checked-in `requirements-cpu-macos-arm64.lock.txt` captures the actual Python 3.12/macOS arm64 validation environment. It is not a universal TPU or Linux lock. Other supported platforms can use the constrained CPU extra above and must record their resolved versions. The CPU extra requires Transformers 4.56+ and below 5; TPU runtime dependencies will be separate.

An optional `--model-path` loads an existing local snapshot offline. In that mode the result explicitly records `snapshot_source: local-unverified`, since a supplied local directory cannot be authenticated just by its name. The checked-in local validation used a snapshot fetched at the pinned revision. Its file hashes are recorded in `contracts/model-files.sha256.json`.

## Shared model and prompt contract

[config/baseline.json](config/baseline.json) selects CPU float32, no quantization, four CPU threads, greedy decoding, batch size 1, at most four generated tokens, and the model's EOS IDs. Eager attention and KV caching are explicit. Generation is unconstrained; raw outputs are retained, and unexpected responses set `valid_label: false` instead of being coerced to HOLD.

The canonical prompt prefix is:

> Classify the market pressure as BUY, SELL, or HOLD. Respond with only one word.

It is followed by a newline, these ordered fields separated by single spaces, and `\nAnswer:`:

```text
sequence=1 symbol=ES bid=5000.00 ask=5000.25 bid_size=20 ask_size=10 last=5000.25 volume=100
```

The entire canonical prompt becomes one user message in the pinned tokenizer's Qwen chat template, with an assistant-generation prefix. Tokenization adds no extra special tokens after rendering the template. [contracts/baseline-tokens.json](contracts/baseline-tokens.json) contains the actual rendered prompt, input token IDs, hashes, EOS information, and reference label encodings for the first fixture. The first generated token is observed with the Transformers streamer callback; results are returned to the client only after generation finishes.

The FPGA team must match weights, chat wrapping, tokenizer, input token IDs, precision, and generation settings before making a matched comparison. CPU float32 is a reference mode, not a matched-precision result against a quantized FPGA. The proposed model remains subject to the FPGA inference IP's capabilities; see [the team plan](docs/TEAM_PLAN.md).

## Input and API

POST `/infer` with a UTF-8 JSON body, for example:

```json
{"format":"simulated-json-v1","event":{"sequence":1,"symbol":"ES","bid":"5000.00","ask":"5000.25","bid_size":20,"ask_size":10,"last":"5000.25","volume":100}}
```

This is a project-defined synthetic snapshot format, **not CME wire data or an SBE decoder**. `symbol` is 1–16 ASCII alphanumeric characters. Integer fields are nonnegative 63-bit values. Prices are exact positive decimal strings below 1e12 with at most 9 fractional places; bid cannot exceed ask. Decimal scale is preserved. Sequence is returned for correlation; the prototype does not reconstruct an order book or enforce stream continuity.

POST `/echo` with the same payload for a separate no-model round trip. Unknown routes return 404, invalid input returns 400, and oversized bodies return 413. Bodies are limited to 64 KiB. Example payloads live in `data/simulated.jsonl`.

## Measurement definitions

All durations use a local monotonic clock. Client and server clocks are never subtracted.

| Metric | Meaning |
| --- | --- |
| `decode_ms` | Validate and normalize the synthetic event after HTTP JSON parsing |
| `prompt_ms`, `tokenize_ms` | Canonical prompt construction and chat rendering/tokenization |
| `preprocessing_ms` | Sum of those three stages |
| `inference_ms` | Generation including prefill and autoregressive decode, excluding detokenization |
| `inference_ttft_ms` | Generation-start to first materialized generated token on the server; null for mock |
| `detokenize_ms` | Decode generated token IDs and trim surrounding whitespace |
| `pipeline_ms` | Decode through detokenization; excludes HTTP JSON parsing |
| `server_handler_ms` | Handler entry through preparing the result; includes body read and JSON parsing, excludes response serialization/send and accept-queue wait |
| `client_rtt_ms` | Client request initiation through reading/parsing the entire response |
| `outside_handler_ms` | RTT minus handler duration, including transport, client work, accept queue, response encoding/send, and measurement noise |
| echo RTT | Separate no-inference round trip; not pure network latency |

Each run stores per-request JSONL plus `summary.json`: dataset hash, model revision, backend/runtime settings, hardware architecture/OS, first request, warmup count, latency percentiles, request throughput, and output-token throughput. Output tokens include any generated EOS token. TTFT is server-observed, not client-observed. “Cold request” means the first request to this already-loaded model, not cold VM/model startup. Model loading is excluded.

The load pattern is sequential closed-loop, fresh HTTP connection per request, with three fixtures repeated. The small checked-in samples validate the path; they do not establish reliable tail latency, arrival-rate capacity, memory bandwidth requirements, or accelerator performance. Those require broader workloads and hardware profiling. Keep simulated FPGA cycle/frequency projections distinct from measured cloud results.

## Runtime references

- [Qwen model card](https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct)
- [Transformers token streaming](https://huggingface.co/docs/transformers/en/generation_features)
- [Google Cloud PyTorch on TPU](https://docs.cloud.google.com/tpu/docs/pytorch-on-tpu): current TorchTPU guidance; no TPU adapter has been validated here.
- [PyTorch/XLA documentation](https://docs.pytorch.org/xla/release/r2.8/learn/api-guide.html): reports deprecation and directs new workloads to TorchTPU. JAX remains another candidate allowed by the proposal.
