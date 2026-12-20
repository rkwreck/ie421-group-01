# IE421 Group 01 — FPGA SmartNIC inference

This project studies whether a pretrained transformer can run directly in an FPGA SmartNIC datapath. The target is to receive Ethernet-encapsulated CME market data, decode events, tokenize records, run inference, and emit a network response without host intervention in the processing path. RTL simulation evaluates functional correctness, latency, throughput, and architectural bottlenecks.

The design decodes a subset of CME MDP 3.0 SBE, queues market records, runs the pretrained integer TinyStories transformer, and sends a BUY, SELL, or HOLD response. The checked-in RTL has separate RX-to-UDP and UDP-payload-to-Ethernet integration tests. In a separate full Ethernet-to-Ethernet Vivado run, one synthetic CME frame produced two byte-exact response frames. At the simulated 100 MHz clock, the first response took 10.685 ms and the transformer accounted for 99.98% of that time.

**Final project report** · [PDF](final%20report/IE421_Group_01_Final_Report.pdf) · [Markdown and Vivado waveforms](final%20report/FINAL_REPORT.md) · [RTL overview](FPGA/README.md) · [Interface contract](FPGA/docs/interface_contract.md)

## Reproduce the RTL study

Run the Vivado/XSim setup and self-checking benches from the FPGA directory. The real model benches check deterministic labels and exact UDP response bytes. The mock stress bench exercises malformed-packet suppression and FIFO backpressure. [Simulation setup](FPGA/README.md#reproduce) · [Existing verification evidence](FPGA/docs/verification.md)

After running the real and mock benches, summarize their timing and stress results from the repository root:

```sh
python3 FPGA/scripts/summarize_simulation.py FPGA/results/evidence
```

The report shows model cycles, per-response latency at the UDP subsystem boundary, observed response rate for the fixture, and FIFO full cycles in the separate mock run. Time conversions use the testbench's nominal 100 MHz clock. Report the fixture, readiness pattern, and clock assumption alongside the cycle counts. [Measurement definitions](FPGA/docs/verification.md#reporting-new-simulation-runs)

The Python CPU/HTTP prototype remains available for independent software smoke tests. The hardware study uses the RTL results as its primary evidence. [Software reference](final%20report/SOFTWARE_REFERENCE.md) · [Team plan](final%20report/TEAM_PLAN.md)
