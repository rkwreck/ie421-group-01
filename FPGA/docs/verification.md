# Verification evidence

## Original processing subsystem evidence

This section preserves the original Vivado/XSim 2025.2.1 behavioral simulation and Vivado RTL lint results recorded before the RX extension.

| Gate | Result |
|---|---|
| Asset/schema/token generation | PASS; 174-byte valid packet, 2 decoded records, exact label IDs and schema hash |
| FIFO | PASS; depth 3, wrap, full/empty, simultaneous push/pop |
| Restricted tokenizer | PASS; exact independent 69-token vector |
| UDP formatter | PASS; exact independent bytes, metadata order, IPv4 and UDP checksums |
| CME decoder | PASS; mixed unknown/template 46, nonempty MBO group, stalls, and truncated rejection; 2 records/1 malformed |
| Mock integrated stress | PASS; malformed suppression, 6-response burst, depth-1 FIFO backpressure; 3456 full cycles |
| Real integer reference | PASS; prompt 0 token 445, scores A/B/C = -4421/-3869/-13532; prompt 1 token 445, -4775/-3716/-13909; repeat exact |
| Real wrapper isolation | PASS; A-B-A requests, prompt 0 repeated exactly; 1,068,258 / 1,052,436 / 1,068,258 core cycles |
| Real end-to-end | PASS; two exact 24-byte SELL UDP datagrams plus IP metadata; completion cycles 1,068,441 and 2,121,025 in the testbench timeline |
| Upstream global-argmax baseline | PASS; all 64 expected tokens; 15,140 to 15,770 cycles/token, average 15,455 |
| U55C RTL lint/elaboration | Completed, 0 errors; 91 findings: 5 ASSIGN-1, 44 ASSIGN-6, 42 RESET-3 |

At the testbench's nominal 100 MHz clock, the isolated model core counts correspond to about 10.68 ms and 10.52 ms. This is a behavioral cycle projection, not achieved U55C frequency. Integrated completion cycles include testbench reset and packet injection, so they are reported as timeline positions rather than mislabeled packet latency.

The original Ross canonical CSV was written to `vivado_agentic_ai_reports/rtl-lint/linter.csv`. All 42 critical RESET-3 findings are in the pinned upstream transformer datapath. Project-authored RTL has no critical lint findings. Remaining warnings include unused observability signals and upstream width/unused-bit findings. A broad reset rewrite was not made because it would change verified upstream pipelines without synthesis/timing evidence.

## Explicit limits

- No implementation, post-route timing, power, hardware, or packet-rate claim was made.
- No U55C shell, CMAC, HBM, PCIe, XDC, clock-domain crossing, or board programming is included.
- Weight ROMs are a BRAM-oriented baseline. HBM placement/streaming is future work.
- Native XSim self-checking benches are used; Cocotb was not introduced because the repository had no supported Cocotb flow.
- The current classifier outputs SELL for both supplied prompts. The test proves real inference and determinism, not semantic classifier quality.
- Lint is `synth_design -lint` on exact part `xcu55c-fsvh2892-2L-e`; it is elaboration/lint evidence, not full synthesis QoR.

## Reporting new simulation runs

Run `scripts/run_tests.ps1 -Mode real` and `-Mode mock` from the FPGA directory, then run `python3 FPGA/scripts/summarize_simulation.py FPGA/results/evidence` from the repository root. The reporter uses the three passing XSim logs and writes JSON to stdout.

- **Functional correctness:** The report requires the passing markers from the isolated real model, integrated real UDP path, and integrated mock stress benches. The benches perform the actual token and response checks.
- **UDP subsystem latency:** The real integration bench records the cycle of the first accepted RX payload beat and the final accepted TX beat for each response. The difference is latency to that response. Both responses belong to the same input packet; the second includes time spent waiting behind the first record.
- **Fixture throughput:** Two completed responses divided by simulated elapsed time from first accepted RX beat to final TX completion. This characterizes a single fixture under the testbench's readiness pattern. Sustained throughput needs a longer real-model workload.
- **Bottleneck evidence:** Isolated real-model cycle counts and the separate mock FIFO full-cycle count help guide investigation. The mock stall counts describe the depth-one stress configuration.

The testbench uses a nominal 100 MHz clock. For older logs without `REAL_INGRESS`, the reporter preserves completion timestamps and their gap and leaves ingress-relative latency and throughput empty. Re-run the updated real bench to collect those measurements. The RX extension below reports Ethernet ingress through UDP output separately. Full Ethernet-to-Ethernet timing still requires TX framing.

## RX extension

The RX path receives a stallable MAC-client Ethernet II frame, checks IPv4 and UDP, and hands validated UDP payload plus metadata to the existing processing top. The frame store retains one frame through validation and payload delivery. See [protocol and drop rules](RX_PROTOCOL_CONTRACT.md) and [wrapper ports](interface_contract.md).

From the `FPGA` directory in Windows PowerShell, use Vivado/XSim 2025.2.1 and Python 3.13. Override the runner's tool paths with `-VivadoBin` and `-Python` if needed. The RX parser bench uses the existing CME fixture and the standard-library vector generator. The processing and model regressions additionally require the pinned upstream RTL, ROM images, and model artifacts described in [model provenance](model_provenance.md).

```powershell
.\scripts\run_tests.ps1 -Mode rx
.\scripts\run_tests.ps1 -Mode rxmock
.\scripts\run_tests.ps1 -Mode rxreal
.\scripts\run_tests.ps1 -Mode all
```

The test logs are in `results/evidence`. The generated `fixtures/generated/rx_manifest.json` maps vector indices to cases. Backpressure and ingress gaps use seed `0x1ace` in the SV bench. Packet variations use Python seed `0x421`.

| RX gate | Evidence |
|---|---|
| Ethernet, IPv4 and UDP logical stages | PASS, `tb_rx_parsers.log` |
| RX top, ordering, alignment, seeded stalls and malformed recovery | PASS, `tb_smartnic_rx_top.log`, 63 vectors with 29 accepts and 34 drops, plus separate 32-cycle metadata and final-beat stalls |
| Reset | PASS, capture, drain, validation, metadata hold and payload hold |
| RX plus mock processing | PASS, 6 exact responses and 3455 full FIFO cycles in `tb_smartnic_rx_processing_mock.log` |
| RX plus real pretrained weights | PASS, two exact 24-byte SELL replies with TX IP metadata and a malformed frame rejected before the CME decoder, `tb_smartnic_rx_processing_real.log` |
| Original processing regressions | PASS, FIFO, tokenizer, UDP formatter, CME decoder, mock stress, real A–B–A isolation, two real UDP datagrams, and 64-token upstream global-argmax baseline |
| U55C RX-only lint and elaboration | Completed with zero errors and zero critical findings. Three ASSIGN-10 warnings identify the unused parts of the shared header snapshot at the three parser inputs. |
| U55C RX + processing lint and elaboration | Completed with zero errors and 94 findings. The three RX ASSIGN-10 warnings are the only additions to the previously recorded counts. All 42 critical RESET-3 findings point to the pinned transformer RTL. |

### RX latency

Counts are differences between rising-edge handshakes with continuous ingress and always-ready metadata and payload sinks. Acceptance interval is first ingress beat to first ingress beat of the next frame of the same size. Projected time assumes 100 MHz.

| Payload bytes | First ingress to metadata (cycles) | Last ingress to first payload (cycles) | First ingress to last payload (cycles) | Frame acceptance interval (cycles) | Projected full latency |
|---:|---:|---:|---:|---:|---:|
| 1 | 20 | 14 | 21 | 23 | 0.21 µs |
| 174 (CME fixture) | 211 | 187 | 234 | 236 | 2.34 µs |
| 1472 (MTU) | 1673 | 1485 | 1857 | 1859 | 18.57 µs |

The real integration test measured 1,068,674 cycles from the first accepted byte beat of the valid Ethernet frame to the final beat of its first UDP reply. The second reply from the same frame completed after 2,121,258 cycles. At 100 MHz those project to 10.687 ms and 21.213 ms respectively and include the configured output stalls.

Physical MAC integration, post-route timing, and board measurements are outside this verification scope. Lint uses the repository batch flow and the AMD Ross report methodology. Vivado 2025.2.1 emits text lint reports. See [AMD UG901](https://docs.amd.com/r/2025.2-English/ug901-vivado-synthesis/Running-the-Linter).

Run `-Mode lint` to refresh the native reports under `vivado_agentic_ai_reports/rtl-lint`. For canonical CSV, run the installed Ross `vivado-rtl-lint/parse_lint_report.py` with input/output pairs `rx_linter.rpt rx_linter.csv` and `linter.rpt rx_processing_linter.csv` in that directory. The integrated counts are 5 ASSIGN-1, 44 ASSIGN-6, 3 ASSIGN-10 and 42 RESET-3. The `all` run and the focused `rx`, `rxmock` and `rxreal` reruns all reached their terminal pass markers.

### Implementation files

- RTL: `rtl/rx_frame_buffer.sv`, `rtl/ethernet_parser.sv`, `rtl/ipv4_parser.sv`, `rtl/udp_parser.sv`, `rtl/smartnic_rx_top.sv`, and `rtl/smartnic_rx_processing_top.sv`.
- Validation: `scripts/generate_rx_vectors.py`, `scripts/run_tests.ps1`, `scripts/lint.tcl`, `tb/tb_rx_parsers.sv`, `tb/tb_smartnic_rx_top.sv`, `tb/tb_smartnic_rx_processing_mock.sv`, and `tb/tb_smartnic_rx_processing_real.sv`.
- Handoff: `.gitignore`, `AGENTS.md`, `README_RX.md`, `docs/RX_PROTOCOL_CONTRACT.md`, `docs/interface_contract.md`, and this file. The repository already ignores local `AGENTS.md`.

### RX synthesis sanity check

PASS, Vivado 2025.2.1 out-of-context synthesis of `smartnic_rx_top` on `xcu55c-fsvh2892-2L-e`. All eight 190×8 frame-store banks inferred LUTRAM. The utilization report lists 1,481 CLB LUTs, including 240 used as distributed RAM, 461 CLB registers, and zero block RAM tiles. The tool reported zero errors and zero critical warnings. Reported warnings include trimmed parser input bits, a device clock-region file notice, and a floorplanning advisory. The run used no XDC. See `results/evidence/rx_banked_synth.log` and `results/evidence/rx_banked_synth_utilization.rpt`.

To reproduce it, open Vivado in Tcl mode from `FPGA` and run:

```tcl
file mkdir results/evidence
read_verilog -sv [list rtl/rx_frame_buffer.sv rtl/ethernet_parser.sv rtl/ipv4_parser.sv rtl/udp_parser.sv rtl/smartnic_rx_top.sv]
synth_design -top smartnic_rx_top -part xcu55c-fsvh2892-2L-e -mode out_of_context
report_utilization -file results/evidence/rx_banked_synth_utilization.rpt
```
