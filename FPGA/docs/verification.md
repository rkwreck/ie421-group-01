# Verification evidence

All results below are fresh Vivado/XSim 2025.2.1 behavioral simulation or Vivado RTL lint evidence on the implementation in this directory. They are not post-route timing or hardware measurements.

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

The final Ross canonical CSV is `vivado_agentic_ai_reports/rtl-lint/linter.csv`; the full native report is beside it. All 42 critical RESET-3 findings are in the pinned upstream transformer datapath. Project-authored RTL has no critical lint findings. Remaining warnings include unused observability signals and upstream width/unused-bit findings. A broad reset rewrite was not made because it would change verified upstream pipelines without synthesis/timing evidence.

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

The testbench uses a nominal 100 MHz clock. For older logs without `REAL_INGRESS`, the reporter preserves completion timestamps and their gap and leaves ingress-relative latency and throughput empty. Re-run the updated real bench to collect those measurements. Full Ethernet timing requires integration of the RX and TX framing blocks.
