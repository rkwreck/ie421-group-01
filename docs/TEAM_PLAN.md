# FPGA SmartNIC study plan

The study evaluates a host-independent processing path in RTL simulation. The intended full path is Ethernet receive → IPv4/UDP extraction → CME SBE decoding → queued market records → restricted tokenization → pretrained transformer inference → response formatting → Ethernet transmit.

| Workstream | Current evidence | Next integration checkpoint |
| --- | --- | --- |
| Ethernet receive | The processing testbench supplies UDP payload bytes and metadata directly. | Connect the RX parser and replay an Ethernet-encapsulated fixture through it. |
| CME decode and inference | The processing RTL covers Template 46 records, FIFO scheduling, tokenizer, and pinned integer TinyStories inference. Unit and integration evidence is documented. | Run the real core through the integrated RX and TX blocks and retain the exact response checks. |
| Network response | `eth_ipv4_tx_framer` adds Ethernet II and IPv4 framing to the UDP datagram. `smartnic_eth_top` produces exact 60-byte response frames from the real core in simulation; a host-side validator is in `nic_pipeline/tx_receiver.py`. | Confirm the benches in XSim, then adapt the 64-bit frame stream to the MAC interface (width conversion and clock crossing). |
| Evaluation | Existing XSim runs establish subsystem correctness, core cycles, completion timestamps, and mock FIFO stress. | Collect accepted-beat latency, response rate, and stall counts. Use the matching fixture and signal boundary for any comparisons. |

## Evaluation

1. Reproduce byte-exact decode, token, and UDP checks. Include truncated input and downstream backpressure.
2. Record latency in cycles from the first accepted input beat to the last accepted beat of each correlated response. One input packet can produce several responses. Widen the measurement to Ethernet only after the lower-layer path is connected and tested.
3. Report response throughput over a stated observation window. Use repeated real-model traffic at controlled offered rates before drawing conclusions about sustained throughput.
4. Use isolated inference cycles and queue or handshake stalls to investigate bottlenecks. Label the mock stress results separately from the real-transformer results.
5. Convert cycles using the simulated clock and describe hardware timing only when implementation or measurements are available.

The existing CPU/HTTP prototype is an optional software reference. The FPGA model and workload are documented in the subsystem's provenance and interface contracts.

[Existing RTL verification](../FPGA/docs/verification.md) · [Model provenance](../FPGA/docs/model_provenance.md) · [Software reference](SOFTWARE_REFERENCE.md)
