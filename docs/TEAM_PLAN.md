# Team starting plan

The software prototype supports the proposal's comparison project. Hardware is still a future integration; no FPGA accelerator has been selected or validated here.

## Initial shared decisions

| Area | Starting choice | Status |
| --- | --- | --- |
| Model | Qwen/Qwen2.5-0.5B-Instruct, commit in config/baseline.json | Small, Apache-2.0 reference model; FPGA IP support still requires feasibility work |
| Local precision | Unquantized float32 on CPU | Reference functionality only |
| TPU | No account, credits, VM, or benchmark yet | Hardware blocked; no paid resources created |
| FPGA precision | Undecided until inference-IP compatibility is proven | Do not compare quantized FPGA projections to CPU float32 as if matched |
| Data | Deterministic synthetic market snapshots, simulated-json-v1 | Not real CME wire format |
| Prompt | Fixed classification prompt wrapped in the pinned Qwen chat template | Match exported token contract across architectures |
| Decoding | Greedy, batch 1, maximum 4 new tokens, model EOS | Record actual output tokens; no forced BUY/SELL/HOLD logits |
| Transport | HTTP POST from host, localhost binding with optional SSH tunnel | Prototype only |
| Measurement | Per-stage timings plus host RTT and independent echo baseline | CPU/reference results only until cloud exists |

A snapshot with skewed bid/ask sizes is not ground-truth BUY/SELL training data. This project studies system performance, not trading profitability; synthetic input has no predictive-accuracy claim.

## First integration tasks

**Rini — software:** maintain input validation, shared prompts, model inference, host/server transport, and benchmark records. Add a real CME decoder when a schema and capture are selected. Add and profile a TPU backend after hardware becomes available. Model loading and one-time compilation must be reported separately from steady-state latency.

**Dilan — receive path:** start Ethernet/IPv4/UDP parsing in simulation. Agree with Arnav on a synthetic binary packet layout or select a specific CME SBE schema before implementing payload offsets. The JSON fixtures are software test inputs, not an RTL wire-format contract. Replay the same market event semantics into both architectures.

**Arnav — inference path:** first prove that a suitable FPGA inference IP supports the selected model architecture, memory footprint, and generation behavior without host assistance. Use contracts/baseline-tokens.json as a reference for the first fixture, including chat wrapping and EOS. If the IP requires another model or quantization, update the shared config and regenerate both sides' fixtures before comparison.

**Thomas — transmit path:** implement UDP/IPv4/Ethernet response formatting and a host receiver. Agree on response payload correlation (sequence ID, output token IDs or text, status) with Arnav. Compare decoded responses against software reference output while recognizing that different precisions can change predictions.

## Milestones

1. Clone the repo and pass the no-dependency tests/smoke run.
2. Run the pinned real model locally and inspect its token contract and raw outputs.
3. Prove FPGA model/IP feasibility and freeze a matching precision plus input/output contract.
4. Choose CME schema/capture or explicitly scope the study to a documented synthetic workload. Build the common packet generator and golden decoded records.
5. Obtain institution/education cloud support or explicitly fund a limited TPU test. Choose runtime only after checking model support. Record hardware, software, precision, and device synchronization.
6. Sweep input/output lengths and request arrival rates. Keep simulated FPGA cycle/frequency projections distinct from measured TPU results. Report tail latency only with adequate sample counts and measured failures.

The repository contains the software starting point; none of the hardware milestones above are marked complete.
